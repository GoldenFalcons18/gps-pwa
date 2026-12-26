package com.goldenfalcons.sailinggps

import android.Manifest
import android.content.*
import android.content.pm.PackageManager
import android.graphics.Color
import android.hardware.*
import android.location.Location
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.view.Surface
import android.view.View
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.goldenfalcons.sailinggps.databinding.ActivityMainBinding
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sin

class MainActivity : AppCompatActivity(), SensorEventListener {

    private lateinit var b: ActivityMainBinding
    private lateinit var waypointStore: WaypointStore
    private val waypoints = mutableListOf<Waypoint>()
    private var activeWaypoint: Waypoint? = null
    private var library = MapLibrary()
    private var pendingExport: ByteArray? = null
    private var pendingMarkCsvText: String? = null
    private var pendingWindCsvText: String? = null
    private val exportMarkCsvDocument = registerForActivityResult(androidx.activity.result.contract.ActivityResultContracts.CreateDocument("text/csv")) { uri ->
        writeLogCsv(uri, pendingMarkCsvText, "マークCSV")
        pendingMarkCsvText = null
    }
    private val exportWindCsvDocument = registerForActivityResult(androidx.activity.result.contract.ActivityResultContracts.CreateDocument("text/csv")) { uri ->
        writeLogCsv(uri, pendingWindCsvText, "風CSV")
        pendingWindCsvText = null
    }

    private lateinit var sensorManager: SensorManager
    private var accel = FloatArray(3)
    private var magnetic = FloatArray(3)
    private var haveAccel = false
    private var haveMagnetic = false
    private var magneticHeading: Double? = null
    private var magneticSampleAt=0L
    private var accelSampleAt=0L
    private var compassAccuracy=SensorManager.SENSOR_STATUS_UNRELIABLE
    private var rotationVectorAvailable=false
    private var rotationSensorType:Int?=null
    private var magneticHardwareAvailable=false

    private var previewListener: android.location.LocationListener? = null
    private var foregroundActive = false
    private var metricUnits: Boolean
        get() = displayPrefs.getBoolean("metricUnits", false)
        set(value) { displayPrefs.edit().putBoolean("metricUnits", value).apply() }
    private var preferGpsHeading: Boolean
        get() = displayPrefs.getBoolean("preferGpsHeading", false)
        set(value) { displayPrefs.edit().putBoolean("preferGpsHeading", value).apply() }
    private var latestHeadingLogAt = 0L
    private var latestFixAt = 0L
    private val uiHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private var quickLocationListener: android.location.LocationListener? = null
    private val clockTick = object : Runnable {
        override fun run() {
            b.tvTime.text = java.text.SimpleDateFormat(if(displayPrefs.getBoolean("twelveHourClock",false)) "h:mm:ss a" else "HH:mm:ss", java.util.Locale.US).format(java.util.Date())
            if(currentDisplayMode>=2) updateNavigationUi()
            updateRecordingDashboard()
            if(currentDisplayMode==4) updateSignalUi()
            updateWindLogLocation?.invoke()
            uiHandler.postDelayed(this, SignalTiming.millisUntilNextSecond(signalNow()))
        }
    }
    private var latestLat: Double? = null
    private var latestLon: Double? = null
    private var latestAltitudeM: Double? = null
    private var latestAccuracyM: Double? = null
    private var latestSpeedMps: Double? = null
    private var latestGpsBearing: Double? = null
    private var pointCount = 0
    private var running = false
    private var recordingPaused = false
    private var pendingStartAfterLocationPermission = false
    private var pendingNewTrack = false
    private var backgroundPermissionPromptShownThisSession = false
    private var gpsGapSeconds = 0L

    private var navigatorMode = false
    private var currentDisplayMode=0
    private val focusHiddenVisibility=mutableMapOf<android.view.View,Int>()
    private val signalRows=mutableListOf<LinearLayout>()
    private val signalRowTimeViews=mutableListOf<TextView>()
    private val signalRowEventIndices=mutableListOf<Int>()
    private var signalActiveIndex=-1
    private var signalClockOffsetMs:Long
        get()=displayPrefs.getLong("signalClockOffsetMs",0L)
        set(value){displayPrefs.edit().putLong("signalClockOffsetMs",value).apply()}
    private lateinit var focusSog:TextView
    private lateinit var focusCog:TextView
    private lateinit var focusBearing:TextView
    private lateinit var focusBearingRelative:TextView
    private lateinit var focusDistance:TextView
    private var smoothedFocusRelativeAngle:Double?=null
    private var windMarkDialog: androidx.appcompat.app.AppCompatDialog? = null
    private var updateWindLogLocation: (() -> Unit)? = null
    private var mapPanel: NavigationMapPanel? = null
    private var mapFullScreen = false
    private val mapHiddenVisibility = linkedMapOf<View, Int>()
    private var mapPreviousScrollY = 0
    private val mapFullScreenBackCallback = object : androidx.activity.OnBackPressedCallback(false) {
        override fun handleOnBackPressed() { setMapFullScreen(false) }
    }
    private val displayPrefs by lazy { getSharedPreferences("display", MODE_PRIVATE) }

    private val logBuffer = ArrayDeque<String>()
    private lateinit var updateChecker: GitHubUpdateChecker

    private val exportWaypointsDocument = registerForActivityResult(androidx.activity.result.contract.ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
        val prepared = pendingExport
        pendingExport = null
        if (uri != null) runCatching {
            val data = requireNotNull(prepared) { "出力対象を選び直してください" }
            contentResolver.openOutputStream(uri, "wt")?.use { it.write(data) } ?: error("保存先を開けません")
            debug("Waypoints exported count=${waypoints.size}")
            Toast.makeText(this, "ウェイポイントを保存しました", Toast.LENGTH_LONG).show()
        }.onFailure { transferError(it) }
    }
    private var refreshMapLibraryAfterImport: (() -> Unit)? = null
    private val importWaypointsDocument = registerForActivityResult(androidx.activity.result.contract.ActivityResultContracts.OpenDocument()) { uri ->
        val refresh = refreshMapLibraryAfterImport
        refreshMapLibraryAfterImport = null
        if (uri != null) Thread {
            val result = runCatching {
                val data = contentResolver.openInputStream(uri)?.use { input ->
                    val bytes = java.io.ByteArrayOutputStream(); val buffer = ByteArray(8192)
                    while (true) { val count = input.read(buffer); if (count < 0) break
                        require(bytes.size() + count <= KmlArchive.MAX_BYTES) { "32MBを超えています" }; bytes.write(buffer, 0, count) }
                    bytes.toByteArray()
                } ?: error("ファイルを開けません")
                KmlArchive.decodeTransfer(data)
            }
            runOnUiThread { if (!isFinishing && !isDestroyed) result.onSuccess { confirmWaypointImport(it, refresh) }.onFailure(::transferError) }
        }.start()
    }
    private fun transferError(error: Throwable) {
        debug("Waypoint transfer failed: ${error.message}")
        androidx.appcompat.app.AlertDialog.Builder(this).setTitle("ウェイポイントの入出力").setMessage("処理できませんでした。既存の地点は削除しません。\n${error.message}").setPositiveButton("OK", null).show()
    }
    private fun confirmWaypointImport(archive: KmlArchive.Import, refresh: (() -> Unit)?) {
        // The recording/editing default does not change where an unfiled archive entry goes.
        val incoming = archive.waypoints.map {
            if (it.group.isBlank()) it.copy(group = MapExportSelection.MAIN_FOLDER) else it
        }
        runCatching {
            val preview = WaypointArchive.merge(waypoints, incoming)
            androidx.appcompat.app.AlertDialog.Builder(this).setTitle("ウェイポイントを取り込みますか？")
                .setMessage("追加 ${preview.added}件・重複 ${preview.skipped}件・図形 ${archive.features.size}件\n${archive.warnings.joinToString("\n")}\n既存の地点と選択中の目標は保持します。")
                .setNegativeButton("キャンセル", null).setPositiveButton("追加する") { _, _ ->
                    runCatching {
                        val merged = WaypointArchive.merge(waypoints, incoming)
                        val mapping = incoming.associate { w -> w.id to (merged.items.firstOrNull { WaypointArchive.sameContent(it,w) }?.id ?: w.id) }
                        val imported = archive.features.map { f -> f.copy(waypointIds=f.waypointIds.map { mapping[it] ?: it }) }
                        val features=library.features.toMutableList()
                        for(f in imported) { if(features.any { it.name==f.name && it.kind==f.kind && it.points(merged.items)==f.points(merged.items) && it.radius==f.radius && it.group==f.group }) continue
                            features += if(features.any { it.id==f.id }) f.copy(id=java.util.UUID.randomUUID().toString()) else f }
                        val updated=library.copy(groups=(library.groups+incoming.map{it.group}+imported.map{it.group}).filter{it.isNotBlank()}.distinct(),features=features)
                        waypointStore.saveLibrary(merged.items,updated); library=updated
                        waypoints.clear(); waypoints.addAll(merged.items); renderWaypointList(); updateNavigationUi()
                        refresh?.invoke()
                        debug("Waypoints imported added=${merged.added} skipped=${merged.skipped}")
                        Toast.makeText(this, "追加 ${merged.added}件・重複 ${merged.skipped}件", Toast.LENGTH_LONG).show()
                    }.onFailure(::transferError)
                }.show()
        }.onFailure(::transferError)
    }

    companion object {
        private const val REQ_LOCATION = 10
        private const val REQ_NOTIFICATIONS = 11
        private const val REQ_BACKGROUND_LOCATION = 12
        // One decimal display: values >= 0.05 kt round to 0.1 kt.
        private const val GPS_COURSE_THRESHOLD_KT = 0.05
    }

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                GpsLoggingService.ACTION_LOCATION -> {
                    latestFixAt = intent.getLongExtra(GpsLoggingService.EXTRA_FIX_ELAPSED, 0L)
                    latestLat = intent.getDoubleExtra(GpsLoggingService.EXTRA_LAT, Double.NaN).takeIf { it.isFinite() }
                    latestLon = intent.getDoubleExtra(GpsLoggingService.EXTRA_LON, Double.NaN).takeIf { it.isFinite() }
                    latestAltitudeM = intent.getDoubleExtra(GpsLoggingService.EXTRA_ALT, Double.NaN).takeIf { it.isFinite() }
                    latestAccuracyM = intent.getFloatExtra(GpsLoggingService.EXTRA_ACCURACY, Float.NaN).toDouble().takeIf { it.isFinite() && it >= 0.0 }
                    latestSpeedMps = intent.getFloatExtra(GpsLoggingService.EXTRA_SPEED, Float.NaN).toDouble().takeIf { it.isFinite() }
                    latestGpsBearing = intent.getDoubleExtra(GpsLoggingService.EXTRA_BEARING, Double.NaN).takeIf { it.isFinite() }
                    rememberDisplayPosition()
                    pointCount = intent.getIntExtra(GpsLoggingService.EXTRA_COUNT, pointCount)
                    gpsGapSeconds = maxOf(gpsGapSeconds,intent.getLongExtra(GpsLoggingService.EXTRA_GAP_SECONDS,0L))
                    b.tvGpsInfo.text = "GPS\n精度 ±%.0f m\n高度 %.0f m".format(intent.getFloatExtra(GpsLoggingService.EXTRA_ACCURACY, 0f), intent.getDoubleExtra(GpsLoggingService.EXTRA_ALT, 0.0))
                    latestLat?.let { lat -> latestLon?.let { lon -> mapPanel?.updateLocation(lat, lon, mapHeading(), recordTrack = true) } }
                    updateNavigationUi()
                    debug("GPS update lat=${latestLat} lon=${latestLon} speed=${latestSpeedMps} bearing=${latestGpsBearing}")
                }
                GpsLoggingService.ACTION_STATUS -> {
                    running = intent.getBooleanExtra(GpsLoggingService.EXTRA_RUNNING, false)
                    recordingPaused = intent.getBooleanExtra(GpsLoggingService.EXTRA_PAUSED, false)
                    pointCount = intent.getIntExtra(GpsLoggingService.EXTRA_COUNT, pointCount)
                    gpsGapSeconds = intent.getLongExtra(GpsLoggingService.EXTRA_GAP_SECONDS, gpsGapSeconds)
                    updateStatusUi()
                    debug("Service status running=$running count=$pointCount")
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        migrateSignalHornDefaults()
        b = ActivityMainBinding.inflate(layoutInflater)
        setContentView(b.root)
        onBackPressedDispatcher.addCallback(this, mapFullScreenBackCallback)
        b.root.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            if (mapFullScreen) resizeFullScreenMap()
        }
        androidx.core.view.ViewCompat.setOnApplyWindowInsetsListener(b.root) { view, insets ->
            val bars = insets.getInsets(androidx.core.view.WindowInsetsCompat.Type.systemBars())
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            insets
        }
        androidx.core.view.ViewCompat.requestApplyInsets(b.root)

        waypointStore = WaypointStore(this)
        library = waypointStore.loadLibrary()
        waypoints += waypointStore.loadAll()
        val activeId = waypointStore.getActiveId()
        activeWaypoint = if (activeId.isNullOrBlank() || activeId == "__none__") null else (waypoints.find { it.id == activeId } ?: waypoints.firstOrNull())
        if (activeWaypoint == null) waypointStore.setActiveId(null) else activeWaypoint?.let { waypointStore.setActiveId(it.id) }

        setupDisplayModes()
        updateChecker = GitHubUpdateChecker(this) { debug(it) }
        b.btnCheckUpdate.text = "更新を確認（${BuildConfig.VERSION_NAME}）"
        b.btnCheckUpdate.setOnClickListener { updateChecker.check(manual = true) }
        setupSpinners()
        setupButtons()
        setupSensors()
        renderWaypointList()
        if (BuildConfig.DEBUG && intent.getBooleanExtra("previewLibraryOverlay", false)) {
            val selected=waypoints.take(3);val ids=selected.map{it.id}
            if(ids.size>=3) { library=MapLibrary(groups=listOf("デモ海域"),features=listOf(
                MapFeature(name="半径200m",kind="circle",waypointIds=ids.take(1),group="デモ海域"),
                MapFeature(name="囲みエリア",kind="area",waypointIds=ids,color="#CC44AA",group="デモ海域"),
                MapFeature(name="地点間の直線",kind="line",waypointIds=ids.take(2),color="#FFFF00",group="デモ海域")))
                waypointStore.saveLibrary(waypoints,library);renderWaypointList();updateNavigationUi();b.root.postDelayed({mapPanel?.showWaypoints()},1000) }
        }
        if (BuildConfig.DEBUG && intent.getBooleanExtra("previewFolderSave",false)) {
            library=library.copy(groups=(library.groups+"港一覧").distinct());waypointStore.saveLibrary(waypoints,library)
            displayPrefs.edit().putString("mainWaypointFolder","港一覧").apply()
            draftMark="港";saveCurrentLocationWaypoint(0.018,0.067)
            b.root.post { editWaypoint(waypoints.last()) }
        }
        if (BuildConfig.DEBUG && intent.getBooleanExtra("previewLibrary", false)) {
            b.root.postDelayed({
                if (!isFinishing && !isDestroyed) {
                    android.util.Log.d("SailingUiBounds", "MAP_LIBRARY opening")
                    showMapLibrary()
                }
            }, 1000)
        }
        if (BuildConfig.DEBUG && intent.getBooleanExtra("previewWaypointEdit", false)) b.root.postDelayed({
            if (!isFinishing && !isDestroyed) waypoints.firstOrNull { it.name == "MAP_TEST\nLINE2" }?.let(::editWaypoint)
        }, 750)
        if (BuildConfig.DEBUG && intent.getBooleanExtra("previewMapOperations", false)) b.root.post { showMapOperations(0.019,0.069) }
        if (BuildConfig.DEBUG && intent.getBooleanExtra("previewNavigationOptions", false)) b.root.post { showNavigationOptions() }
        if (BuildConfig.DEBUG) {
            when {
                intent.getBooleanExtra("previewMainMenu", false) -> b.root.postDelayed({ showNavigationMenu() }, 350)
                intent.getBooleanExtra("previewModePicker", false) -> b.root.postDelayed({ showDisplayModePicker() }, 350)
                intent.getBooleanExtra("previewStartTimer", false) -> b.root.postDelayed({ setDisplayMode(3) }, 350)
                intent.getBooleanExtra("previewSettings", false) -> b.root.postDelayed({ showSettings() }, 350)
                intent.getBooleanExtra("previewWaypointList", false) -> b.root.postDelayed({ showWaypointManager() }, 350)
                intent.getBooleanExtra("previewTrackList", false) -> b.root.postDelayed({ showTrackList() }, 350)
            }
        }
        if (BuildConfig.DEBUG && intent.getBooleanExtra("clearTarget", false)) clearTarget()
        if (BuildConfig.DEBUG && intent.getBooleanExtra("tapCurrentWaypoint", false)) {
            b.root.postDelayed({ b.btnCurrentWp.performClick() }, 1000)
        }
        if (BuildConfig.DEBUG && intent.getBooleanExtra("previewAppearance", false)) b.root.post {
            WaypointAppearanceDialog.show(this, "灯台", "#12ABCD") { mark, color ->
                (waypoints.firstOrNull { it.name == "MAP_TEST\nLINE2" } ?: activeWaypoint)?.let { original ->
                    val changed = original.copy(mark = mark, color = color)
                    val index = waypoints.indexOfFirst { it.id == original.id }
                    if (index >= 0) waypoints[index] = changed
                    if (activeWaypoint?.id == original.id) activeWaypoint = changed
                    waypointStore.saveAll(waypoints, synchronous = true); renderWaypointList(); updateNavigationUi()
                    debug("Appearance fixture saved")
                }
            }
        }

        updateNavigationUi()
        updateStatusUi()
        requestNeededPermissions()
        if (BuildConfig.DEBUG) {
            var previousBounds = ""
            var previousSignalSettingsBounds = ""
            b.root.viewTreeObserver.addOnGlobalLayoutListener {
                val button = android.graphics.Rect()
                val map = android.graphics.Rect()
                if (b.btnCurrentWp.getGlobalVisibleRect(button)) {
                    val bounds = "CURRENT_BUTTON bounds=${button.left},${button.top},${button.right},${button.bottom}"
                    if (bounds != previousBounds) {
                        previousBounds = bounds
                        Log.d("SailingUiBounds", bounds)
                    }
                }
                val mapLocation = IntArray(2)
                b.mapContainer.getLocationOnScreen(mapLocation)
                val mapBounds = "MAP_CONTAINER bounds=${mapLocation[0]},${mapLocation[1]},${mapLocation[0]+b.mapContainer.width},${mapLocation[1]+b.mapContainer.height}"
                Log.d("SailingUiBounds", mapBounds)
                val signalButton = android.graphics.Rect()
                val signalBounds = if (b.btnSignalSettings.getGlobalVisibleRect(signalButton))
                    "SIGNAL_SETTINGS bounds=${signalButton.left},${signalButton.top},${signalButton.right},${signalButton.bottom}" else ""
                if (signalBounds.isNotEmpty() && signalBounds != previousSignalSettingsBounds) {
                    previousSignalSettingsBounds = signalBounds
                    Log.d("SailingUiBounds", signalBounds)
                }
            }
        }

        debug("MainActivity onCreate / waypoints=${waypoints.size}")
    }

    override fun onStart() {
        super.onStart()
        val filter = IntentFilter().apply {
            addAction(GpsLoggingService.ACTION_LOCATION)
            addAction(GpsLoggingService.ACTION_STATUS)
        }
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(receiver, filter)
        }
    }

    override fun onStop() {
        runCatching { unregisterReceiver(receiver) }
        super.onStop()
    }

    override fun onResume() {
        super.onResume()
        foregroundActive = true
        if (::b.isInitialized && hasBackgroundLocationPermission() && pendingStartAfterLocationPermission) {
            pendingStartAfterLocationPermission = false
            startGpsLoggingWithPermission()
        }
        if(displayPrefs.getBoolean("keepScreenAwake",false)) window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        startPreview()
        uiHandler.removeCallbacks(clockTick)
        uiHandler.post(clockTick)
        mapPanel?.resume()
        if (rotationVectorAvailable) {
            rotationSensorType?.let(sensorManager::getDefaultSensor)?.also {
                sensorManager.registerListener(this, it, SensorManager.SENSOR_DELAY_GAME)
            }
        } else {
            sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)?.also {
                sensorManager.registerListener(this, it, SensorManager.SENSOR_DELAY_GAME)
            }
            sensorManager.getDefaultSensor(Sensor.TYPE_MAGNETIC_FIELD)?.also {
                sensorManager.registerListener(this, it, SensorManager.SENSOR_DELAY_GAME)
            }
        }
        debug("Compass sensors registered")
        updateChecker.check()
        if(currentDisplayMode==4 && ::b.isInitialized) { buildSignalRows(); updateSignalUi() }
    }

    override fun onPause() {
        foregroundActive = false
        stopPreview()
        uiHandler.removeCallbacks(clockTick)
        cancelQuickLocation()
        mapPanel?.pause()
        sensorManager.unregisterListener(this)
        debug("Compass sensors unregistered")
        super.onPause()
    }

    private fun setupDisplayModes() {
        setupFocusPanel()
        b.root.addOnLayoutChangeListener { _,_,_,_,_,_,_,_,_ -> resizeImmersiveDashboard() }
        b.btnFocusMode.text="セーリング"
        b.tvModeTitle.setOnClickListener { setDisplayMode(if(currentDisplayMode in 0..2) currentDisplayMode + 1 else 0) }
        b.tvModeTitle.isClickable = true
        b.tvModeTitle.isFocusable = true
        b.btnFocusMode.setOnClickListener { setDisplayMode(2) }
        b.btnTimerMode.setOnClickListener { setDisplayMode(3) }
        b.btnSignalMode.visibility=android.view.View.GONE
        b.btnFocusMenu.setOnClickListener { showNavigationMenu() }
        b.btnFocusNorth.setOnClickListener { displayPrefs.edit().putBoolean("instrumentMagnetic",!displayPrefs.getBoolean("instrumentMagnetic",false)).apply();updateNavigationUi() }
        b.btnSpeedMode.setOnClickListener { setDisplayMode(0) }
        b.btnNavigatorMode.setOnClickListener { setDisplayMode(true) }
        b.btnMenu.setOnClickListener { showNavigationMenu() }
        b.btnSetTarget.setOnClickListener { showNavigationOptions() }
        b.startTimerPreset.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_dropdown_item, listOf("1分","3分","5分","10分"))
        b.startTimerPreset.setSelection(displayPrefs.getInt("startTimerPreset",2).coerceIn(0,3))
        b.startTimerPreset.onItemSelectedListener = object : android.widget.AdapterView.OnItemSelectedListener {
            override fun onNothingSelected(parent: android.widget.AdapterView<*>?) = Unit
            override fun onItemSelected(parent: android.widget.AdapterView<*>?, view: View?, position: Int, id: Long) {
                displayPrefs.edit().putInt("startTimerPreset", position).apply()
                updateStartTimerUi()
            }
        }
        listOf(1, 3, 5, 10).forEachIndexed { index, minutes ->
            b.startTimerPresetButtons.addView(androidx.appcompat.widget.AppCompatButton(this).apply {
                text = "${minutes}分"
                isAllCaps = false
                minWidth = 0
                minimumWidth = 0
                setTextColor(Color.WHITE)
                configurePhoneButton(this, 0xff2c2c2e.toInt(), Color.WHITE, timerPill = true)
                setOnClickListener {
                    val prefs = displayPrefs.edit().putInt("startTimerPreset", index)
                    if (displayPrefs.getLong("startTimerEndAt", 0L) <= System.currentTimeMillis()) {
                        prefs.remove("startTimerEndAt").remove("startTimerPausedSeconds")
                    }
                    prefs.apply()
                    b.startTimerPreset.setSelection(index)
                    updateStartTimerUi()
                }
            }.apply {
                if (BuildConfig.DEBUG) doOnLayoutForPreview("timer-preset-$minutes")
            }, LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(4); marginEnd = dp(4) })
        }
        if (BuildConfig.DEBUG) listOf(
            b.btnStartTimer to "timer-toggle", b.btnAlignStartTimer to "timer-align", b.btnResetTimer to "timer-reset",
            b.btnCaptureOuterMark to "timer-outer-mark", b.btnCaptureSignalBoat to "timer-signal-boat"
        ).forEach { (view, label) -> view.doOnLayoutForPreview(label) }
        configurePhoneButton(b.btnStartTimer, 0xff34c759.toInt(), Color.WHITE, timerPill = true)
        listOf(b.btnCaptureOuterMark, b.btnCaptureSignalBoat, b.btnAlignStartTimer, b.btnResetTimer).forEach {
            configurePhoneButton(it, 0xff47300d.toInt(), 0xffffb442.toInt(), timerPill = true)
        }
        listOf(b.btnSignalOrange, b.btnSignalIndividualRecall, b.btnSignalGeneralRecall, b.btnSignalPostponement, b.btnSignalNFlag).forEach {
            configurePhoneButton(it, 0xffe9e9eb.toInt(), 0xff171717.toInt(), 12f)
        }
        b.btnCaptureOuterMark.setOnClickListener { captureStartLineEndpoint("outer") }
        b.btnCaptureSignalBoat.setOnClickListener { captureStartLineEndpoint("signal") }
        b.btnStartTimer.setOnClickListener { toggleStartTimer() }
        b.btnAlignStartTimer.setOnClickListener { alignStartTimerToNearestMinute() }
        b.btnResetTimer.setOnClickListener { resetStartTimerAndLine() }
        val standardProfileIndex=SignalSequence.profiles.indexOfFirst { it.id=="standard-start" }.coerceAtLeast(0)
        if (displayPrefs.getInt("signalProfileSchemaVersion", 0) < 3) {
            displayPrefs.edit().putInt("signalFlagProfileIndex", standardProfileIndex)
                .putInt("signalDurationIndexV2", 0)
                .putInt("signalProfileSchemaVersion", 3)
                .apply()
        }
        // Start rule and preparation signal are one setting, edited in Signal Settings.
        val selectedStartRule=displayPrefs.getString("signalStartRule", displayPrefs.getString("signalPrepFlag", "P")) ?: "P"
        val selectedPrepFlag=SignalSequence.preparationFlagForStartRule(selectedStartRule)
        displayPrefs.edit().putString("signalStartRule", if(selectedStartRule=="black") "Black" else selectedStartRule)
            .putString("signalPrepFlag",selectedPrepFlag).apply()
        buildSignalRows()
        b.btnSignalSettings.setOnClickListener { startActivity(Intent(this, SignalSettingsActivity::class.java)) }
        val hornSettingsExpanded=displayPrefs.getBoolean("signalHornSettingsExpanded",false)
        b.signalHornSettingsContainer.visibility=if(hornSettingsExpanded) View.VISIBLE else View.GONE
        b.btnSignalHornSettingsToggle.text=if(hornSettingsExpanded) "ホーン設定 ▾" else "ホーン設定 ▸"
        b.btnSignalHornSettingsToggle.setOnClickListener {
            val expand=b.signalHornSettingsContainer.visibility!=View.VISIBLE
            b.signalHornSettingsContainer.visibility=if(expand) View.VISIBLE else View.GONE
            b.btnSignalHornSettingsToggle.text=if(expand) "ホーン設定 ▾" else "ホーン設定 ▸"
            displayPrefs.edit().putBoolean("signalHornSettingsExpanded",expand).apply()
        }
        b.btnSignalOrange.setOnClickListener {
            val current = if (displayPrefs.getBoolean("signalOrangeManualOverride", false))
                displayPrefs.getBoolean("signalOrangeManualUp", false)
            else displayPrefs.getBoolean("signalOrangeDisplayedUp", false)
            val edit=displayPrefs.edit().putBoolean("signalOrangeManualOverride", true).putBoolean("signalOrangeManualUp", !current)
            if(current) edit.remove("signalOrangeRaisedAtMs") else edit.putLong("signalOrangeRaisedAtMs",signalNow())
            edit.apply()
            if(!current) playSignalHorn(listOf(0))
            updateSignalUi()
        }
        b.btnSignalIndividualRecall.setOnClickListener { toggleIndividualRecall() }
        b.btnSignalNFlag.setOnClickListener { toggleAbandonFlag() }
        b.btnSignalInterrupt.setOnClickListener { showSignalInterruptDialog() }
        b.btnSignalStop.setOnClickListener { resetSignalSequence() }
        b.btnSignalGeneralRecall.setOnClickListener { toggleGeneralRecall() }
        b.btnSignalPostponement.setOnClickListener { togglePostponement() }
        b.btnSignalStart.setOnClickListener { toggleSignalSequence() }
        b.btnSignalReset.setOnClickListener { showSignalScheduleDialog() }
        if (BuildConfig.DEBUG) b.btnSignalReset.doOnLayoutForPreview("signal-clock")
        b.btnSignalZero.visibility = View.GONE
        fun bindSignalSeek(seek: android.widget.SeekBar, valueLabel: android.widget.TextView, key: String,
                           defaultValue: Int, minimum: Int, maximum: Int, step: Int, percentage: Boolean = false) {
            val stored = displayPrefs.getInt(key, defaultValue).coerceIn(minimum, maximum)
            seek.max = (maximum - minimum) / step
            seek.progress = ((stored - minimum + step / 2) / step).coerceIn(0, seek.max)
            fun render(value: Int) {
                if (percentage) {
                    valueLabel.text = "$value%"
                } else {
                    // Preserve the precision of already saved legacy values
                    // until the user explicitly moves this slider.
                    val format = if (value % 100 == 0) "%.1f秒" else "%.2f秒"
                    valueLabel.text = String.format(java.util.Locale.US, format, value / 1000.0)
                }
            }
            render(stored)
            seek.setOnSeekBarChangeListener(object : android.widget.SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(seekBar: android.widget.SeekBar?, progress: Int, fromUser: Boolean) {
                    if (!fromUser) return
                    val value = minimum + progress * step
                    displayPrefs.edit().putInt(key, value).apply()
                    render(value)
                }
                override fun onStartTrackingTouch(seekBar: android.widget.SeekBar?) {}
                override fun onStopTrackingTouch(seekBar: android.widget.SeekBar?) {}
            })
        }
        b.signalHornEnabled.isChecked = displayPrefs.getBoolean("signalHornEnabled", true)
        b.signalHornEnabled.setOnCheckedChangeListener { _, checked -> displayPrefs.edit().putBoolean("signalHornEnabled", checked).apply() }
        bindSignalSeek(b.signalVolume, b.tvSignalVolume, "signalHornVolume", 80, 0, 100, 5, percentage = true)
        bindSignalSeek(b.signalShortHorn, b.tvSignalShortHorn, "signalShortHornMs", 3100, 100, 10000, 100)
        bindSignalSeek(b.signalHornLength, b.tvHornLength, "signalHornMs", 5100, 100, 10000, 100)
        bindSignalSeek(b.signalGap, b.tvSignalGap, "signalGapMs", 1100, 100, 3000, 100)
        val initialMode = when {
            BuildConfig.DEBUG && intent.getBooleanExtra("previewWindMarkLog", false) -> 5
            BuildConfig.DEBUG && intent.getBooleanExtra("previewFocus", false) -> 2
            else -> displayPrefs.getInt("displayMode", if (displayPrefs.getBoolean("navigator", false)) 1 else 0)
        }
        setDisplayMode(initialMode)
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).roundToInt()

    private fun configurePhoneButton(button: Button, fill: Int, foreground: Int, size: Float = 16f, timerPill: Boolean = false) {
        val states = arrayOf(intArrayOf(-android.R.attr.state_enabled), intArrayOf())
        val disabled = if (fill == 0xffe9e9eb.toInt()) 0xffededed.toInt() else 0xff29292b.toInt()
        val colors = android.content.res.ColorStateList(states, intArrayOf(disabled, fill))
        val shape = android.graphics.drawable.GradientDrawable().apply {
            cornerRadius = dp(if (timerPill) 24 else 7).toFloat()
            setColor(colors)
        }
        button.background = android.graphics.drawable.RippleDrawable(
            android.content.res.ColorStateList.valueOf(0x33aaaaaa),
            if (timerPill) android.graphics.drawable.InsetDrawable(shape, 0, dp(5), 0, dp(5)) else shape, null
        )
        button.backgroundTintList = null
        button.setTextColor(android.content.res.ColorStateList(states, intArrayOf(0xff8e8e93.toInt(), foreground)))
        button.textSize = size
        button.minimumWidth = 0
        button.minimumHeight = dp(44)
        button.minWidth = 0
        button.minHeight = dp(44)
        button.isAllCaps = false
        val verticalPadding = if (timerPill) dp(6) else 0
        button.setPadding(dp(10), verticalPadding, dp(10), verticalPadding)
    }

    private fun setupFocusPanel() {
        val largeReadingSp=(resources.configuration.screenWidthDp * 0.48f).toInt().coerceIn(84, 190)
        fun card(label:String,color:Int,valueMaxSp:Int=84):Pair<LinearLayout,TextView> {
            val column=LinearLayout(this).apply {
                orientation=LinearLayout.VERTICAL; gravity=android.view.Gravity.CENTER; setPadding(6,6,6,6)
                background=android.graphics.drawable.GradientDrawable().apply { setColor(Color.BLACK); setStroke(2,Color.GRAY); cornerRadius=10f }
            }
            val title=TextView(this).apply {
                text=label; textSize=if(label.contains("目標方位")) 18f else 16f; setTextColor(Color.LTGRAY)
                if(label.isBlank()) visibility=android.view.View.GONE
                gravity=android.view.Gravity.CENTER; setSingleLine()
                androidx.core.widget.TextViewCompat.setAutoSizeTextTypeUniformWithConfiguration(this,10,18,1,android.util.TypedValue.COMPLEX_UNIT_SP)
            }
            column.addView(title,LinearLayout.LayoutParams(-1,-2))
            val value=TextView(this).apply {
                text="—"; setTextColor(color); textSize=valueMaxSp.toFloat()
                typeface=android.graphics.Typeface.create(android.graphics.Typeface.MONOSPACE, android.graphics.Typeface.BOLD); gravity=android.view.Gravity.CENTER
                maxLines = 1
                setHorizontallyScrolling(false)
                ellipsize = null
                includeFontPadding=false
                layoutParams=LinearLayout.LayoutParams(-1,0,1f)
                androidx.core.widget.TextViewCompat.setAutoSizeTextTypeUniformWithConfiguration(
                    this,18,valueMaxSp,1,android.util.TypedValue.COMPLEX_UNIT_SP
                )
            }
            column.addView(value)
            return column to value
        }
        val (sogCard,sogValue)=card("SOG / "+if(metricUnits) "km/h" else "knot",Color.GREEN,largeReadingSp)
        focusSog=sogValue
        b.focusPanel.addView(sogCard,LinearLayout.LayoutParams(-1,0,1f).apply { setMargins(0,4,0,4) })
        val (cogCard,cogValue)=card("COG（真北）",Color.WHITE,largeReadingSp)
        focusCog=cogValue
        b.focusPanel.addView(cogCard,LinearLayout.LayoutParams(-1,0,1f).apply { setMargins(0,4,0,4) })
        val targetRow=LinearLayout(this).apply { orientation=LinearLayout.HORIZONTAL }
        val (targetCard,targetValue)=card("目標方位（真北）",Color.rgb(255,170,0),64)
        focusBearing=targetValue
        focusBearingRelative=TextView(this).apply {
            text="—° · —時方向";textSize=20f;setTextColor(Color.WHITE);gravity=android.view.Gravity.CENTER
            setSingleLine();includeFontPadding=false
            androidx.core.widget.TextViewCompat.setAutoSizeTextTypeUniformWithConfiguration(this,13,20,1,android.util.TypedValue.COMPLEX_UNIT_SP)
        }
        targetCard.addView(focusBearingRelative,LinearLayout.LayoutParams(-1,-2))
        targetCard.setOnClickListener { showNavigationOptions() }
        targetCard.contentDescription="目標方位。タップして目標地点を変更"
        targetRow.addView(targetCard,LinearLayout.LayoutParams(0,-1,1f).apply { setMargins(0,4,4,4) })
        val (distanceCard,distanceValue)=card("目標距離（nm）",Color.WHITE,72)
        focusDistance=distanceValue
        targetRow.addView(distanceCard,LinearLayout.LayoutParams(0,-1,1f).apply { setMargins(4,4,0,4) })
        b.focusPanel.addView(targetRow,LinearLayout.LayoutParams(-1,0,1f))
        b.focusPanel.setOnLongClickListener { showNavigationMenu(); true }
    }

    private fun signalNow():Long=System.currentTimeMillis()+signalClockOffsetMs
    private fun currentSignalDurationMinutes():Int = 14

    private fun orangeRaiseTimeMs(now:Long=signalNow()):Long? {
        if(displayPrefs.getBoolean("signalOrangeManualOverride",false)) {
            return if(displayPrefs.getBoolean("signalOrangeManualUp",false)) displayPrefs.getLong("signalOrangeRaisedAtMs",0L).takeIf { it>0L } else null
        }
        val restart=displayPrefs.getBoolean("signalRestartMode",false)
        val start=if(restart) displayPrefs.getLong("signalRestartAt",0L) else displayPrefs.getLong("signalElapsedStartAt",0L)
        val paused=if(restart) displayPrefs.getLong("signalRestartPausedElapsedMs",-1L) else displayPrefs.getLong("signalPausedElapsedMs",-1L)
        if(!restart && start>now) return null
        val base=when {
            start>0L -> start
            paused>=0L -> (if(restart) displayPrefs.getLong("signalRestartPausedAtMs",now) else displayPrefs.getLong("signalPausedAtMs",now))-paused
            else -> return null
        }
        val elapsed=if(start>0L) (now-start).coerceAtLeast(0L) else paused
        return SignalSequence.raisedFlagTimeMs(currentSignalEvents(),"橙",elapsed,base)
    }

    private fun buildSignalRows() {
        b.signalSequenceContainer.removeAllViews();signalRows.clear();signalRowTimeViews.clear();signalRowEventIndices.clear();signalActiveIndex=-1
        currentSignalEvents().forEachIndexed { eventIndex,event ->
            val row=LinearLayout(this).apply {
                orientation=LinearLayout.HORIZONTAL;gravity=android.view.Gravity.CENTER_VERTICAL;setPadding(7,3,7,3)
                layoutParams=LinearLayout.LayoutParams(-1,(26*resources.displayMetrics.density).roundToInt()).apply {setMargins(0,1,0,1)}
                background=android.graphics.drawable.GradientDrawable().apply {setColor(0xffeeeeee.toInt());cornerRadius=3f}
            }
            row.addView(TextView(this).apply {text=if(event.raised) "↑" else "↓";textSize=19f;setTextColor(Color.BLACK);gravity=android.view.Gravity.CENTER;layoutParams=LinearLayout.LayoutParams(32,-1)})
            val flagArtworkRow=LinearLayout(this).apply {
                orientation=LinearLayout.HORIZONTAL
                gravity=android.view.Gravity.CENTER_VERTICAL
                event.flagMarks.forEach { mark ->
                    val artwork=SignalFlagArtworkView(this@MainActivity,mark.id)
                    artwork.show(mark,event.raised)
                    addView(artwork,LinearLayout.LayoutParams(38,-1).apply {setMargins(2,0,2,0)})
                }
                layoutParams=LinearLayout.LayoutParams(-2,-1).apply {setMargins(2,0,6,0)}
            }
            row.addView(flagArtworkRow)
            row.addView(TextView(this).apply {text=event.title;textSize=13f;setTextColor(Color.BLACK);gravity=android.view.Gravity.CENTER_VERTICAL;layoutParams=LinearLayout.LayoutParams(0,-1,1f)})
            val eventTime=TextView(this).apply {text=signalEventTimeLabel(event,displayPrefs.getBoolean("signalRestartMode",false));textSize=12f;setTextColor(Color.DKGRAY);typeface=android.graphics.Typeface.MONOSPACE}
            row.addView(eventTime);signalRowTimeViews+=eventTime;signalRowEventIndices+=eventIndex
            row.addView(TextView(this).apply { text=event.hornPulses.joinToString(""){if(it==0)"●" else "—"};textSize=12f;setTextColor(Color.DKGRAY);gravity=android.view.Gravity.CENTER;layoutParams=LinearLayout.LayoutParams(42,-1) })
            b.signalSequenceContainer.addView(row);signalRows+=row
        }
    }

    private fun currentSignalEvents():List<SignalEvent> {
        val hasRun=displayPrefs.getLong("signalElapsedStartAt",0L)>0L || displayPrefs.getLong("signalPausedElapsedMs",-1L)>=0L
        val restartMode=displayPrefs.getBoolean("signalRestartMode",false)
        if(!restartMode && hasRun) {
            SignalSequence.decodeEvents(displayPrefs.getString("signalRunEventsJSON",null))?.takeIf { it.isNotEmpty() }?.let { return it }
        }
        val events=configuredSignalEvents()
        val orangeRaisedAt=displayPrefs.getLong("signalOrangeRaisedAtMs",0L)
        val restartAt=displayPrefs.getLong("signalRestartAt",0L)
        if(restartMode && displayPrefs.getBoolean("signalOrangeManualOverride",false) && displayPrefs.getBoolean("signalOrangeManualUp",false) && orangeRaisedAt>0L && restartAt>0L) return SignalSequence.recordingManualOrangeRaise(events,orangeRaisedAt,restartAt)
        return events
    }

    private fun configuredSignalEvents(
        restartMode: Boolean = displayPrefs.getBoolean("signalRestartMode", false),
        skipFinalEvent: Boolean = displayPrefs.getBoolean("signalSkipFinalEvent", false)
    ): List<SignalEvent> {
        val prep=SignalSequence.preparationFlagForStartRule(
            displayPrefs.getString("signalStartRule", displayPrefs.getString("signalPrepFlag","P")) ?: "P"
        )
        val orange=displayPrefs.getBoolean("signalOrangeEnabled",true)
        val profile=SignalSequence.profiles.indexOfFirst { it.id=="standard-start" }.coerceAtLeast(0)
        val profileId=SignalSequence.profiles[profile].id
        val orangeRemoved=displayPrefs.getInt("signalOrangeRemovedAfterMinutes",4)
        val orangeDisplayed=displayPrefs.getInt("signalOrangeDisplayedMinutes",5)
        val className=displayPrefs.getString("signalSelectedClassName","クラス旗") ?: "クラス旗"
        val base=if(restartMode) SignalSequence.restartEvents(prep,orange,orangeRemoved,className) else {
            SignalSequence.events(currentSignalDurationMinutes(),profile,prep,orange,orangeRemoved,className,orangeDisplayed)
        }
        val all=if(!restartMode && profileId=="standard-start") {
            val legacy=displayPrefs.getStringSet("signalStartEntries",setOf("Class · T−5:00 · 掲揚 · 短音")) ?: emptySet()
            val ordered=displayPrefs.getString("signalStartEntriesOrderJSON",null)?.let { raw -> runCatching {
                val array=org.json.JSONArray(raw)
                (0 until array.length()).map { array.optString(it) }.filter { it in legacy }
            }.getOrNull() }.orEmpty()
            val rows=(ordered+(legacy-ordered.toSet()).sorted()).distinct()
            SignalSequence.configuredStandardEvents(
                base=base,
                entries=rows,
                referenceOffset=SignalSequence.startReferenceOffset(profileId,orange,orangeDisplayed),
                orangeRemovedAfterMinutes=orangeRemoved,
                raceDelayEnabled=displayPrefs.getBoolean("signalRaceDelayEnabled",false),
                raceDelayMinutes=displayPrefs.getInt("signalRaceDelayMinutes",0)
            ) ?: base
        } else base
        return if(skipFinalEvent && all.size>1) all.dropLast(1) else all
    }

    private fun freezeConfiguredSignalEvents():List<SignalEvent> = configuredSignalEvents().also { events ->
        displayPrefs.edit().putString("signalRunEventsJSON",SignalSequence.encodeEvents(events)).apply()
    }

    private fun signalEventTimeLabel(event:SignalEvent,restart:Boolean):String {
        val now=signalNow()
        val restartAt=displayPrefs.getLong("signalRestartAt",0L)
        val restartPaused=displayPrefs.getLong("signalRestartPausedElapsedMs",-1L)
        val sequenceStart=when {
            restart && restartAt>0L -> restartAt
            restart && restartPaused>=0L -> displayPrefs.getLong("signalRestartPausedAtMs",now)-restartPaused
            displayPrefs.getLong("signalElapsedStartAt",0L)>0L -> displayPrefs.getLong("signalElapsedStartAt",0L)
            displayPrefs.getLong("signalPausedElapsedMs",-1L)>=0L -> displayPrefs.getLong("signalPausedAtMs",now)-displayPrefs.getLong("signalPausedElapsedMs",0L)
            else -> 0L
        }
        if(sequenceStart==0L) {
            val events=currentSignalEvents()
            val zero=events.getOrNull(SignalSequence.raceStartEventIndex(events) ?: -1)?.secondsAfterStart ?: 0
            val offset=event.secondsAfterStart-zero
            if(offset==0) return "T+00:00"
            return (if(offset<0) "T−" else "T+")+"%02d:%02d".format(abs(offset)/60,abs(offset)%60)
        }
        return java.text.SimpleDateFormat("HH:mm:ss",java.util.Locale.JAPAN).format(java.util.Date(sequenceStart+event.secondsAfterStart*1000L))
    }

    private fun pauseSignalForManualEvent() {
        val now=signalNow()
        if(displayPrefs.getBoolean("signalRestartMode",false)) {
            val restartAt=displayPrefs.getLong("signalRestartAt",0L)
            if(restartAt>0L && now>=restartAt) {
                displayPrefs.edit().putLong("signalRestartPausedElapsedMs",now-restartAt).putLong("signalRestartPausedAtMs",now).remove("signalRestartAt").apply()
            } else if(restartAt>now) {
                displayPrefs.edit().putLong("signalRestartPausedElapsedMs",0L).putLong("signalRestartPausedAtMs",restartAt).remove("signalRestartAt").apply()
            }
        } else {
            val startAt=displayPrefs.getLong("signalElapsedStartAt",0L)
            if(startAt>0L) displayPrefs.edit().putLong("signalPausedElapsedMs",(now-startAt).coerceAtLeast(0L)).putLong("signalPausedAtMs",maxOf(now,startAt)).remove("signalElapsedStartAt").apply()
        }
    }

    private fun toggleAbandonFlag() {
        val wasUp=displayPrefs.getBoolean("signalAbandonFlagUp",false)
        if(!wasUp && !canOperateRaceSignals()) return
        if(!wasUp) {
            pauseSignalForManualEvent()
            displayPrefs.edit().putBoolean("signalIndividualRecallFlagUp",false).putBoolean("signalGeneralRecallFlagUp",false)
                .putBoolean("signalPostponementFlagUp",false).putBoolean("signalAbandonFlagUp",true).apply()
            playSignalHorn(SignalSequence.abandonRaise.hornPulses)
        } else {
            displayPrefs.edit().putBoolean("signalAbandonFlagUp",false).putBoolean("signalRestartMode",true)
                .putLong("signalRestartAt",SignalTiming.restartWarningAt(signalNow())).putLong("signalRestartPausedElapsedMs",-1L).remove("signalRestartPausedAtMs")
                .putInt("signalLastFiredIndex",-1).apply()
            playSignalHorn(SignalSequence.abandonLower.hornPulses)
        }
        signalActiveIndex=-1;buildSignalRows();updateSignalUi()
    }

    private fun showSignalInterruptDialog() {
        val choices=arrayOf("停止（待機状態へ戻る）","延期（AP旗）","最後のスタートを再実施（N旗）","中止したスタートを再実施（N旗）","レースを続行","キャンセル")
        androidx.appcompat.app.AlertDialog.Builder(this).setTitle("中断").setItems(choices) { _,which ->
            when(which) {
                0 -> resetSignalSequence()
                1 -> togglePostponement()
                2,3 -> toggleAbandonFlag()
                4 -> {
                    val pending = displayPrefs.getLong("signalElapsedStartAt", 0L) > signalNow()
                    val paused = displayPrefs.getLong("signalPausedElapsedMs", -1L) >= 0 ||
                        displayPrefs.getLong("signalRestartPausedElapsedMs", -1L) >= 0
                    if (!pending && paused) toggleSignalSequence()
                }
            }
        }.show()
    }

    private fun showSignalScheduleDialog() {
        val dialog = androidx.appcompat.app.AppCompatDialog(this)
        val selected = java.util.Calendar.getInstance().apply {
            timeInMillis = SignalTiming.scheduledStartAt(System.currentTimeMillis(), 120)
        }
        var atRaceStart = false
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(6), dp(16), dp(20))
        }
        val group = listGroup()
        val modes = LinearLayout(this)
        val choices = listOf("シーケンス開始", "スタート信号").map { label ->
            listButton(label) {}.also { modes.addView(it, LinearLayout.LayoutParams(0, -2, 1f)) }
        }
        val error = TextView(this).apply {
            textSize = 13f
            setTextColor(Color.rgb(255, 105, 97))
            setPadding(dp(12), dp(6), dp(12), dp(6))
        }
        fun markSelected() = choices.forEachIndexed { index, control ->
            control.isSelected = (index == 1) == atRaceStart
            control.background = if (control.isSelected) listBackground(0xff48484a.toInt(), 7) else null
        }
        choices.forEachIndexed { index, control -> control.setOnClickListener {
            atRaceStart = index == 1
            error.text = ""
            markSelected()
        } }
        markSelected()
        group.addView(modes)
        fun showTime(pattern: String) = java.text.SimpleDateFormat(pattern, java.util.Locale.getDefault()).format(selected.time)
        val date = listButton("") {}
        val time = listButton("") {}
        fun refreshValues() {
            date.text = "日付　${showTime("yyyy/MM/dd")}"
            time.text = "時刻　${showTime("HH:mm")}"
            error.text = ""
        }
        date.setOnClickListener {
            android.app.DatePickerDialog(this, { _, year, month, day ->
                selected.set(java.util.Calendar.YEAR, year)
                selected.set(java.util.Calendar.DAY_OF_MONTH, 1)
                selected.set(java.util.Calendar.MONTH, month)
                selected.set(java.util.Calendar.DAY_OF_MONTH, day)
                refreshValues()
            }, selected.get(java.util.Calendar.YEAR), selected.get(java.util.Calendar.MONTH),
                selected.get(java.util.Calendar.DAY_OF_MONTH)).show()
        }
        time.setOnClickListener {
            android.app.TimePickerDialog(this, { _, hour, minute ->
                selected.set(java.util.Calendar.HOUR_OF_DAY, hour)
                selected.set(java.util.Calendar.MINUTE, minute)
                refreshValues()
            }, selected.get(java.util.Calendar.HOUR_OF_DAY), selected.get(java.util.Calendar.MINUTE), true).show()
        }
        refreshValues()
        group.addView(date)
        group.addView(time)
        content.addView(group)
        content.addView(TextView(this).apply {
            text = "時刻は分単位で予約し、秒は00秒に揃えます。スタート時刻を選ぶと、選択中のシーケンスに必要な先行時間を差し引きます。"
            textSize = 13f
            setTextColor(Color.LTGRAY)
            setPadding(dp(12), dp(10), dp(12), 0)
        })
        content.addView(error)
        val book = listButton("予約") {
            val events = configuredSignalEvents(restartMode = false, skipFinalEvent = false)
            val lead = events.getOrNull(SignalSequence.raceStartEventIndex(events) ?: -1)?.secondsAfterStart ?: 300
            val startAt = SignalTiming.sequenceStartForSelection(selected.timeInMillis, signalClockOffsetMs, if (atRaceStart) lead else 0)
            if (startAt <= signalNow()) {
                error.text = "選択した時刻は過ぎているか、シーケンス開始に必要な先行時間がありません。未来の時刻を選んでください。"
            } else {
                scheduleSignalStart(startAt, events)
                dialog.dismiss()
            }
        }
        if (BuildConfig.DEBUG) listOf(
            choices[0] to "schedule-sequence", choices[1] to "schedule-race", book to "schedule-book"
        ).forEach { (view, label) -> view.doOnLayoutForPreview(label) }
        showPhoneListSheet(dialog, "開始時刻を予約", "キャンセル", content, rightAction = book)
    }

    private fun scheduleSignalStart(startAt: Long, frozen: List<SignalEvent>) {
        displayPrefs.edit().putBoolean("signalSkipFinalEvent", false)
            .putString("signalRunEventsJSON",SignalSequence.encodeEvents(frozen)).putBoolean("signalRestartMode",false).putBoolean("signalIndividualRecallFlagUp",false)
            .putBoolean("signalGeneralRecallFlagUp",false).putBoolean("signalPostponementFlagUp",false).putBoolean("signalAbandonFlagUp",false)
            .putLong("signalElapsedStartAt",startAt).remove("signalPausedElapsedMs").remove("signalPausedAtMs")
            .remove("signalRestartAt").remove("signalRestartPausedElapsedMs").remove("signalRestartPausedAtMs").putInt("signalLastFiredIndex",-1)
            .remove("signalPostponementLowerAtMs").remove("signalPostponementWarningAtMs")
            .remove("signalOrangeManualOverride").remove("signalOrangeManualUp").remove("signalOrangeRaisedAtMs").apply()
        signalActiveIndex=-1;buildSignalRows();updateSignalUi()
    }

    private fun toggleIndividualRecall() {
        if(displayPrefs.getBoolean("signalGeneralRecallFlagUp",false) || displayPrefs.getBoolean("signalPostponementFlagUp",false) || displayPrefs.getBoolean("signalAbandonFlagUp",false)) return
        val wasUp=displayPrefs.getBoolean("signalIndividualRecallFlagUp",false)
        if(!wasUp && !canOperateRaceSignals()) return
        if(!wasUp) {
            displayPrefs.edit().putBoolean("signalIndividualRecallFlagUp",true).apply()
            playSignalHorn(SignalSequence.individualRecallRaise.hornPulses)
        } else displayPrefs.edit().putBoolean("signalIndividualRecallFlagUp",false).apply()
        updateSignalUi()
    }

    private fun toggleGeneralRecall() {
        val wasUp=displayPrefs.getBoolean("signalGeneralRecallFlagUp",false)
        if(!wasUp && !canOperateRaceSignals()) return
        if(!wasUp && displayPrefs.getBoolean("signalAbandonFlagUp",false)) return
        if(!wasUp) {
            pauseSignalForManualEvent()
            displayPrefs.edit().putBoolean("signalIndividualRecallFlagUp",false).putBoolean("signalPostponementFlagUp",false)
                .putBoolean("signalRestartMode",false).putLong("signalRestartAt",0L).putBoolean("signalAbandonFlagUp",false).putBoolean("signalGeneralRecallFlagUp",true).apply()
            playSignalHorn(SignalSequence.generalRecallRaise.hornPulses)
        } else {
            displayPrefs.edit().putBoolean("signalGeneralRecallFlagUp",false).putBoolean("signalRestartMode",true)
                .putLong("signalRestartAt",SignalTiming.restartWarningAt(signalNow())).putLong("signalRestartPausedElapsedMs",-1L).remove("signalRestartPausedAtMs").putInt("signalLastFiredIndex",-1).apply()
            playSignalHorn(SignalSequence.generalRecallLower.hornPulses)
        }
        signalActiveIndex=-1;buildSignalRows();updateSignalUi()
    }

    private fun togglePostponement() {
        val wasUp=displayPrefs.getBoolean("signalPostponementFlagUp",false)
        val scheduledLower=displayPrefs.getLong("signalPostponementLowerAtMs",0L)
        if(!wasUp && (displayPrefs.getBoolean("signalGeneralRecallFlagUp",false) || displayPrefs.getBoolean("signalAbandonFlagUp",false))) return
        if(!wasUp) {
            val orangeAt=orangeRaiseTimeMs()
            pauseSignalForManualEvent()
            displayPrefs.edit().putBoolean("signalIndividualRecallFlagUp",false).putBoolean("signalGeneralRecallFlagUp",false)
                .putBoolean("signalRestartMode",false).putLong("signalRestartAt",0L).putBoolean("signalPostponementFlagUp",true).putBoolean("signalAbandonFlagUp",false)
                .remove("signalPostponementLowerAtMs").remove("signalPostponementWarningAtMs").apply()
            if(orangeAt!=null) displayPrefs.edit().putBoolean("signalOrangeManualOverride",true).putBoolean("signalOrangeManualUp",true).putLong("signalOrangeRaisedAtMs",orangeAt).apply()
            playSignalHorn(SignalSequence.postponementRaise.hornPulses)
        } else if(scheduledLower>0L) {
            // Cancel the pending restart; AP remains raised and the orange flag stays untouched.
            displayPrefs.edit().putBoolean("signalRestartMode",false).putLong("signalRestartAt",0L)
                .remove("signalPostponementLowerAtMs").remove("signalPostponementWarningAtMs")
                .putLong("signalRestartPausedElapsedMs",-1L).remove("signalRestartPausedAtMs").apply()
        } else {
            val now=signalNow()
            var orangeAt=orangeRaiseTimeMs(now)
            val orangeEnabled=displayPrefs.getBoolean("signalOrangeEnabled",true)
            val raiseOrangeNow=orangeEnabled && orangeAt==null
            if(raiseOrangeNow) {
                orangeAt=now
                displayPrefs.edit().putBoolean("signalOrangeManualOverride",true).putBoolean("signalOrangeManualUp",true).putLong("signalOrangeRaisedAtMs",now).apply()
                playSignalHorn(listOf(0))
            }
            val orangeInterval=displayPrefs.getInt("signalOrangeDisplayedMinutes",5)
            val warningAt=SignalTiming.postponementRestartWarningAt(now,orangeAt,orangeInterval,orangeEnabled)
            val lowerAt=SignalTiming.postponementApLowerAt(now,orangeAt,orangeInterval,orangeEnabled)
            displayPrefs.edit().putBoolean("signalRestartMode",true).putLong("signalRestartAt",warningAt)
                .putLong("signalPostponementWarningAtMs",warningAt).putLong("signalPostponementLowerAtMs",lowerAt)
                .putLong("signalRestartPausedElapsedMs",-1L).remove("signalRestartPausedAtMs").putInt("signalLastFiredIndex",-1).apply()
            if(lowerAt<=now) processPostponementSchedule(now)
        }
        signalActiveIndex=-1;buildSignalRows();updateSignalUi()
    }

    private fun processPostponementSchedule(now:Long) {
        val lowerAt=displayPrefs.getLong("signalPostponementLowerAtMs",0L)
        if(lowerAt<=0L || now<lowerAt || !displayPrefs.getBoolean("signalPostponementFlagUp",false)) return
        displayPrefs.edit().putBoolean("signalPostponementFlagUp",false).remove("signalPostponementLowerAtMs").apply()
        playSignalHorn(SignalSequence.postponementLower.hornPulses)
    }

    private fun canOperateRaceSignals():Boolean {
        val now=signalNow()
        val restartMode=displayPrefs.getBoolean("signalRestartMode",false)
        val mainStart=displayPrefs.getLong("signalElapsedStartAt",0L)
        val restartStart=displayPrefs.getLong("signalRestartAt",0L)
        val mainPaused=displayPrefs.getLong("signalPausedElapsedMs",-1L)
        val restartPaused=displayPrefs.getLong("signalRestartPausedElapsedMs",-1L)
        val hasStarted=mainStart>0L || mainPaused>=0L || restartStart>0L || restartPaused>=0L
        val eventList=currentSignalEvents()
        val raceStartOffset=(eventList.getOrNull(SignalSequence.raceStartEventIndex(eventList) ?: -1)?.secondsAfterStart ?: 0)*1000L
        val sequenceBase=when {
            restartMode && restartStart>0L -> restartStart
            restartMode && restartPaused>=0L -> displayPrefs.getLong("signalRestartPausedAtMs",now)-restartPaused
            mainStart>0L -> mainStart
            mainPaused>=0L -> displayPrefs.getLong("signalPausedAtMs",now)-mainPaused
            else -> 0L
        }
        val raceStartPending=sequenceBase>0L && sequenceBase+raceStartOffset>now
        return SignalMastLayout.canOperateRaceSignals(
            hasStarted=hasStarted,
            firstActionPending=mainStart>now || raceStartPending,
            restartPending=restartStart>now
        )
    }

    private fun resetSignalSequence() {
        displayPrefs.edit().remove("signalElapsedStartAt").remove("signalPausedElapsedMs").remove("signalPausedAtMs").remove("signalLastFiredIndex")
            .remove("signalRunEventsJSON")
            .remove("signalOrangeManualOverride").remove("signalOrangeManualUp").remove("signalOrangeRaisedAtMs")
            .remove("signalPostponementLowerAtMs").remove("signalPostponementWarningAtMs")
            .remove("signalRestartAt").remove("signalRestartPausedElapsedMs").remove("signalRestartPausedAtMs")
            .putBoolean("signalRestartMode",false).putBoolean("signalIndividualRecallFlagUp",false)
            .putBoolean("signalGeneralRecallFlagUp",false).putBoolean("signalPostponementFlagUp",false).putBoolean("signalAbandonFlagUp",false).putBoolean("signalSkipFinalEvent",false).apply()
        signalActiveIndex=-1;buildSignalRows();updateSignalUi()
    }

    private fun toggleSignalSequence() {
        if(displayPrefs.getBoolean("signalGeneralRecallFlagUp",false) || displayPrefs.getBoolean("signalPostponementFlagUp",false) || displayPrefs.getBoolean("signalAbandonFlagUp",false)) return
        val now=signalNow()
        if(!displayPrefs.getBoolean("signalRestartMode",false) && displayPrefs.getLong("signalElapsedStartAt",0L)>now) { resetSignalSequence();return }
        val events=currentSignalEvents()
        val totalMs=(events.lastOrNull()?.secondsAfterStart ?: 0)*1000L
        var rebuildRows = false
        if(displayPrefs.getBoolean("signalRestartMode",false)) {
            val restartAt=displayPrefs.getLong("signalRestartAt",0L)
            val paused=displayPrefs.getLong("signalRestartPausedElapsedMs",-1L)
            when {
                restartAt>now -> return
                restartAt>0L && now-restartAt<totalMs -> displayPrefs.edit().putLong("signalRestartPausedElapsedMs",now-restartAt).putLong("signalRestartPausedAtMs",now).remove("signalRestartAt").apply()
                paused>=0L && paused<totalMs -> displayPrefs.edit().putLong("signalRestartAt",now-paused).remove("signalRestartPausedElapsedMs").remove("signalRestartPausedAtMs").apply()
                else -> displayPrefs.edit().putLong("signalRestartAt",now).putLong("signalRestartPausedElapsedMs",-1L).remove("signalRestartPausedAtMs").putInt("signalLastFiredIndex",-1)
                    .remove("signalOrangeManualOverride").remove("signalOrangeManualUp").apply()
            }
        } else {
            val startAt=displayPrefs.getLong("signalElapsedStartAt",0L)
            val paused=displayPrefs.getLong("signalPausedElapsedMs",-1L)
            val elapsed=if(startAt>0L) (now-startAt).coerceAtLeast(0L) else paused
            when {
                startAt>0L && elapsed<totalMs -> displayPrefs.edit().putLong("signalPausedElapsedMs",elapsed).putLong("signalPausedAtMs",maxOf(now,startAt)).remove("signalElapsedStartAt").apply()
                paused>=0L && paused<totalMs -> displayPrefs.edit().putLong(
                    "signalElapsedStartAt",
                    if(paused==0L) SignalTiming.scheduledStartAt(now,displayPrefs.getInt("signalMinimumTimeToFirstAction",15))
                    else now-paused
                ).remove("signalPausedElapsedMs").remove("signalPausedAtMs").apply()
                else -> {
                    val frozen=freezeConfiguredSignalEvents()
                    val raisedOrangeAt=displayPrefs.getLong("signalOrangeRaisedAtMs",0L)
                    val orangeTimeline=if(displayPrefs.getBoolean("signalOrangeManualOverride",false) && displayPrefs.getBoolean("signalOrangeManualUp",false) && raisedOrangeAt>0L)
                        SignalSequence.eventsStartingAtFirstClassWarning(frozen)?.let { events ->
                            val start=SignalTiming.startAfterOrangeRaise(now,raisedOrangeAt,displayPrefs.getInt("signalOrangeDisplayedMinutes",5),displayPrefs.getInt("signalMinimumTimeToFirstAction",15))
                            start to SignalSequence.recordingManualOrangeRaise(events,raisedOrangeAt,start)
                        } else null
                    val timeline=orangeTimeline?.second ?: frozen
                    val start=orangeTimeline?.first ?: SignalTiming.scheduledStartAt(now,displayPrefs.getInt("signalMinimumTimeToFirstAction",15))
                    val edit=displayPrefs.edit().putLong("signalElapsedStartAt",start)
                        .putString("signalRunEventsJSON",SignalSequence.encodeEvents(timeline)).remove("signalPausedElapsedMs").remove("signalPausedAtMs").putInt("signalLastFiredIndex",-1)
                    if(orangeTimeline==null) edit.remove("signalOrangeManualOverride").remove("signalOrangeManualUp").remove("signalOrangeRaisedAtMs")
                    edit.apply()
                    rebuildRows = true
                }
            }
        }
        signalActiveIndex=-1
        if(rebuildRows) buildSignalRows()
        updateSignalUi()
    }

    private fun playSignalHorn(pulses: List<Int>) {
        if (pulses.isEmpty() || !displayPrefs.getBoolean("signalHornEnabled",true)) return
        val volume=displayPrefs.getInt("signalHornVolume",80).coerceIn(0,100)
        if(volume==0) return
        val longMs = displayPrefs.getInt("signalHornMs", 5100).coerceIn(100, 10000)
        val shortMs = displayPrefs.getInt("signalShortHornMs",3100).coerceIn(100,10000)
        val gapMs = displayPrefs.getInt("signalGapMs",1100).coerceIn(100,3000)
        val rate = 22_050
        val gapSamples = rate * gapMs / 1000
        val pulseSamples = pulses.map { rate * (if (it == 0) shortMs else longMs) / 1000 }
        val pcm = ShortArray(pulseSamples.sum() + gapSamples * maxOf(0, pulses.size - 1))
        var cursor = 0
        pulses.forEachIndexed { pulseIndex, pulse ->
            val count = pulseSamples[pulseIndex]
            val duration = count.toDouble() / rate
            val gain = volume / 100.0
            for (i in 0 until count) {
                val t = i.toDouble() / rate
                val attack = (t / 0.08).coerceIn(0.0, 1.0)
                val release = ((duration - t) / 0.18).coerceIn(0.0, 1.0)
                val envelope = minOf(attack, release)
                // Two detuned horn tones with harmonics create the brassy air-horn timbre.
                val lower = 370.0 - 9.0 * (t / duration)
                val upper = 440.0 - 11.0 * (t / duration)
                val horn = 0.50 * sin(2 * Math.PI * lower * t) +
                    0.42 * sin(2 * Math.PI * upper * t) +
                    0.22 * sin(2 * Math.PI * lower * 2 * t) +
                    0.18 * sin(2 * Math.PI * upper * 2 * t) +
                    0.10 * sin(2 * Math.PI * lower * 3 * t) +
                    0.08 * sin(2 * Math.PI * upper * 3 * t)
                pcm[cursor++] = (horn * envelope * gain * 0.62 * Short.MAX_VALUE)
                    .toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
            }
            if (pulseIndex < pulses.lastIndex) cursor += gapSamples
        }
        val track = AudioTrack.Builder()
            .setAudioAttributes(android.media.AudioAttributes.Builder()
                .setUsage(android.media.AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
            .setAudioFormat(AudioFormat.Builder().setSampleRate(rate).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
            .setBufferSizeInBytes(AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT).coerceAtLeast(pcm.size * 2))
            .setTransferMode(AudioTrack.MODE_STATIC).build()
        track.write(pcm, 0, pcm.size)
        track.setVolume(1f)
        track.play()
        uiHandler.postDelayed({ runCatching { track.stop(); track.release() } }, (pcm.size * 1000L / rate) + 250L)
    }

    private fun migrateSignalHornDefaults() {
        val prefs = displayPrefs
        if (prefs.getBoolean("signalHornTimingPresetMigrated", false)) return
        val edit = prefs.edit()
        if (prefs.getInt("signalShortHornMs", 220) == 220) edit.putInt("signalShortHornMs", 3100)
        if (prefs.getInt("signalHornMs", 700) == 700) edit.putInt("signalHornMs", 5100)
        if (prefs.getInt("signalGapMs", 180) == 180) edit.putInt("signalGapMs", 1100)
        edit.putBoolean("signalHornTimingPresetMigrated", true).apply()
    }

    private fun updateSignalUi() {
        if(!::b.isInitialized) return
        val now=signalNow()
        processPostponementSchedule(now)
        val offset=signalClockOffsetMs
        b.tvNictStatus.text=if(offset==0L) "NICT未同期" else "ntp.nict.jp 同期済み（差 ${if(offset>=0) "+" else ""}${offset} ms）"
        val restartMode=displayPrefs.getBoolean("signalRestartMode",false)
        val restartAt=displayPrefs.getLong("signalRestartAt",0L)
        val restartPaused=displayPrefs.getLong("signalRestartPausedElapsedMs",-1L)
        val waitingForRestart=restartMode && restartAt>now
        val profileIndex=SignalSequence.profiles.indexOfFirst { it.id=="standard-start" }.coerceAtLeast(0)
        val duration=currentSignalDurationMinutes()
        val prepFlag=displayPrefs.getString("signalPrepFlag","P") ?: "P"
        val events=currentSignalEvents()
        val totalSeconds=events.lastOrNull()?.secondsAfterStart ?: 0
        val raceStartIndex=SignalSequence.raceStartEventIndex(events)
        val raceStartOffsetMs=events.getOrNull(raceStartIndex ?: -1)?.secondsAfterStart?.times(1000L) ?: 0L
        val normalStartAt=displayPrefs.getLong("signalElapsedStartAt",0L)
        val normalPaused=displayPrefs.getLong("signalPausedElapsedMs",-1L)
        val waitingForFirstSignal=!restartMode && normalStartAt>now
        val startAt=if(restartMode) restartAt else normalStartAt
        val elapsedMs=when {
            restartMode && restartAt>0L -> (now-restartAt).coerceAtLeast(0L)
            restartMode && restartPaused>=0L -> restartPaused
            normalStartAt>0L -> (now-normalStartAt).coerceAtLeast(0L)
            normalPaused>=0L -> normalPaused
            else -> 0L
        }
        val elapsedSeconds=elapsedMs/1000.0
        val started=restartMode || normalStartAt>0L || normalPaused>=0L
        val raceStartAt=when {
            restartMode && restartAt>0L -> restartAt+raceStartOffsetMs
            restartMode && restartPaused>=0L -> displayPrefs.getLong("signalRestartPausedAtMs",now)+raceStartOffsetMs-restartPaused
            normalStartAt>0L -> normalStartAt+raceStartOffsetMs
            normalPaused>=0L -> displayPrefs.getLong("signalPausedAtMs",now)+raceStartOffsetMs-normalPaused
            else -> 0L
        }
        val raceStartPending=started && raceStartAt>now
        val running=if(waitingForRestart) false else if(restartMode) restartAt>0L && restartAt<=now && elapsedSeconds<totalSeconds else normalStartAt>0L && normalStartAt<=now && elapsedSeconds<totalSeconds
        val completed=started && !waitingForRestart && elapsedSeconds>=totalSeconds
        val active=when {
            waitingForRestart -> events.indexOfFirst { it.id!=SignalSequence.MANUAL_ORANGE_RAISE_RECORD_ID }.coerceAtLeast(0)
            waitingForFirstSignal || !started -> -1
            else -> {
                val operational=events.withIndex().filter { it.value.id!=SignalSequence.MANUAL_ORANGE_RAISE_RECORD_ID }
                val operationalIndex=SignalTiming.activeEventIndex(elapsedSeconds,operational.map { it.value.secondsAfterStart }).coerceIn(0,operational.lastIndex)
                operational[operationalIndex].index
            }
        }
        val raceSignalControlsEnabled=SignalMastLayout.canOperateRaceSignals(
            hasStarted=started,
            firstActionPending=waitingForFirstSignal || raceStartPending,
            restartPending=waitingForRestart
        ) || (displayPrefs.getBoolean("signalOrangeManualOverride",false) && !displayPrefs.getBoolean("signalOrangeManualUp",false))
        val highlighted=if(!started || raceStartPending) raceStartIndex ?: SignalSequence.initialEventIndex(profileIndex) else active
        val currentEventIndex=active.coerceAtLeast(0).let { index -> if(events.getOrNull(index)?.id==SignalSequence.MANUAL_ORANGE_RAISE_RECORD_ID) events.indexOfFirst { it.id!=SignalSequence.MANUAL_ORANGE_RAISE_RECORD_ID }.coerceAtLeast(0) else index }
        val event=events[currentEventIndex]
        if(started && !waitingForRestart && active!=signalActiveIndex && events.getOrNull(active)?.let(SignalSequence::shouldReleaseManualOrangeOverride)==true) {
            displayPrefs.edit().remove("signalOrangeManualOverride").remove("signalOrangeManualUp").remove("signalOrangeRaisedAtMs").apply()
        }
        val clock=java.text.SimpleDateFormat("HH:mm:ss",java.util.Locale.JAPAN).format(java.util.Date(now))
        val raceStartEvent=events.getOrNull(raceStartIndex ?: -1)
        val raceStartName=raceStartEvent?.flagMarks?.firstOrNull()?.id?.removePrefix("class-")?.let { "クラス旗 $it 降下／スタート時刻" } ?: "クラス旗降下／スタート時刻"
        b.tvSignalStartName.text=raceStartName
        b.tvSignalStartAt.text=if(raceStartAt>0L) java.text.SimpleDateFormat("HH:mm:ss",java.util.Locale.JAPAN).format(java.util.Date(raceStartAt)) else "TBD"
        val rowBase=when {
            restartMode && restartAt>0L -> restartAt
            restartMode && restartPaused>=0L -> displayPrefs.getLong("signalRestartPausedAtMs",now)-restartPaused
            normalStartAt>0L -> normalStartAt
            normalPaused>=0L -> displayPrefs.getLong("signalPausedAtMs",now)-normalPaused
            else -> 0L
        }
        b.tvSignalClock.text=clock
        val apLowerAt=displayPrefs.getLong("signalPostponementLowerAtMs",0L)
        val apLowerRemainingMs=(apLowerAt-now).coerceAtLeast(0L)
        val signalTimelineNowMs=if(waitingForFirstSignal || waitingForRestart) now else rowBase+elapsedMs
        val upcomingEvent=if(rowBase>0L && !completed) {
            events.withIndex()
                .filter {
                    val candidate = it.value
                    // At the restart anchor, the orange state row is not a signal.
                    val orangeState = waitingForRestart && candidate.secondsAfterStart == 0 &&
                        candidate.raised && candidate.hornPulses.isEmpty() && candidate.flag == "橙"
                    rowBase+candidate.secondsAfterStart*1000L>signalTimelineNowMs &&
                        candidate.id!=SignalSequence.MANUAL_ORANGE_RAISE_RECORD_ID && !orangeState
                }
                .minByOrNull { it.value.secondsAfterStart }
        } else null
        val upcomingEventRemainingMs=upcomingEvent?.let {
            rowBase+it.value.secondsAfterStart*1000L-signalTimelineNowMs
        }
        val apLowerIsNext=waitingForRestart && displayPrefs.getBoolean("signalPostponementFlagUp",false) && apLowerAt>now
        val nextActionRemainingMs=if(apLowerIsNext) apLowerRemainingMs else upcomingEventRemainingMs
        val nextActionTitle=if(apLowerIsNext) "AP降下" else upcomingEvent?.value?.title ?: when {
            completed -> "シーケンス終了"
            waitingForRestart -> "再予告信号待ち"
            waitingForFirstSignal -> event.title
            else -> "次の信号待ち"
        }
        val nextArrow = if (!apLowerIsNext && upcomingEvent?.value?.raised == true) "↑" else "↓"
        b.tvSignalTitle.text = "$nextArrow  $nextActionTitle"
        b.tvSignalCountdown.text=nextActionRemainingMs?.let { remaining ->
            val seconds=SignalTiming.countdownSeconds(remaining.coerceAtLeast(0L)/1000.0)
            "%02d:%02d".format(seconds/60,seconds%60)
        } ?: "--:--"
        b.tvSignalNextLabel.text=when {
            nextActionRemainingMs != null -> nextActionTitle
            raceStartPending -> "スタートまで"
            waitingForRestart -> "次の予告信号まで"
            waitingForFirstSignal -> "クラス旗掲揚まで"
            !started -> "開始待ち"
            completed -> "シーケンス終了"
            recordingPaused -> "一時停止"
            !running -> "待機中"
            else -> "レース経過"
        }
        val orangeEnabled=displayPrefs.getBoolean("signalOrangeEnabled",true)
        val raised=when {
            waitingForRestart || waitingForFirstSignal || !started -> mutableListOf()
            else -> SignalSequence.flagsAtEvents(events,elapsedSeconds).filter { it.raised }.toMutableList()
        }
        when {
            displayPrefs.getBoolean("signalGeneralRecallFlagUp",false) -> { raised.clear(); raised+=SignalFlagState("第一代表",0xFF1769FF.toInt(),true,false) }
            displayPrefs.getBoolean("signalPostponementFlagUp",false) -> {
                val withAp=SignalMastLayout.flagsWhilePostponementRaised(raised)
                raised.clear(); raised.addAll(withAp)
            }
            displayPrefs.getBoolean("signalAbandonFlagUp",false) -> { raised.clear(); raised+=SignalFlagState("N",0xFF1769FF.toInt(),true,false) }
            displayPrefs.getBoolean("signalIndividualRecallFlagUp",false) -> raised+=SignalFlagState("X",0xFFFFFFFF.toInt(),true,false)
        }
        displayPrefs.edit().putBoolean("signalOrangeDisplayedUp",raised.any { it.id=="橙" }).apply()
        if(displayPrefs.getBoolean("signalOrangeManualOverride",false)) {
            raised.removeAll { it.id=="橙" }
            if(displayPrefs.getBoolean("signalOrangeManualUp",false)) raised+=SignalFlagState("橙",0xFFF58A00.toInt(),true,false)
        }
        signalRowEventIndices.forEachIndexed { rowIndex,eventIndex ->
            val rowEvent=events.getOrNull(eventIndex) ?: return@forEachIndexed
            val row=signalRows.getOrNull(rowIndex) ?: return@forEachIndexed
            val orangeRaiseAlreadyDone=rowEvent.id!=SignalSequence.MANUAL_ORANGE_RAISE_RECORD_ID && rowEvent.flag=="橙" && rowEvent.raised && raised.any { it.id=="橙" }
            row.visibility=if(orangeRaiseAlreadyDone) View.GONE else View.VISIBLE
            signalRowTimeViews.getOrNull(rowIndex)?.text=if(rowBase>0L) java.text.SimpleDateFormat("HH:mm:ss",java.util.Locale.JAPAN).format(java.util.Date(rowBase+rowEvent.secondsAfterStart*1000L)) else signalEventTimeLabel(rowEvent,restartMode)
        }
        b.btnSignalOrange.text=if(raised.any { it.id=="橙" }) "橙旗 降下" else "橙旗 掲揚"
        b.btnSignalOrange.visibility=View.VISIBLE
        b.signalMast.show(raised,true)
        b.btnSignalStart.text=when {waitingForRestart->"再予告待ち";waitingForFirstSignal->"クラス旗待ち（取消）";running->"一時停止";started && !completed->"再開";completed->"開始";else->"開始"}
        val xUp=displayPrefs.getBoolean("signalIndividualRecallFlagUp",false)
        val generalUp=displayPrefs.getBoolean("signalGeneralRecallFlagUp",false)
        val apUp=displayPrefs.getBoolean("signalPostponementFlagUp",false)
        val nUp=displayPrefs.getBoolean("signalAbandonFlagUp",false)
        val canRaiseX=raceSignalControlsEnabled && prepFlag in listOf("P","I") && !generalUp && !apUp && !nUp
        val canRaiseGeneral=raceSignalControlsEnabled && !apUp && !nUp
        val canRaiseAp=!generalUp && !nUp
        val canRaiseN=raceSignalControlsEnabled
        b.btnSignalStart.isEnabled=!waitingForRestart && !generalUp && !apUp && !nUp
        b.btnSignalStart.visibility=if(b.btnSignalStart.isEnabled) View.VISIBLE else View.GONE
        b.btnSignalInterrupt.isEnabled=started || waitingForRestart
        b.btnSignalInterrupt.visibility=if(b.btnSignalInterrupt.isEnabled) View.VISIBLE else View.GONE
        b.btnSignalStop.visibility=if(started || waitingForRestart) View.VISIBLE else View.GONE
        b.btnSignalIndividualRecall.text=if(xUp) "X旗 降下" else "個別リコール X旗"
        b.btnSignalIndividualRecall.isEnabled=xUp || canRaiseX
        b.btnSignalIndividualRecall.visibility=if(b.btnSignalIndividualRecall.isEnabled) View.VISIBLE else View.GONE
        b.btnSignalGeneralRecall.text=if(generalUp) "第一代表旗 降下" else "ゼネラルリコール"
        b.btnSignalGeneralRecall.isEnabled=generalUp || canRaiseGeneral
        b.btnSignalGeneralRecall.visibility=if(b.btnSignalGeneralRecall.isEnabled) View.VISIBLE else View.GONE
        b.btnSignalPostponement.text=if(apUp) {
            if(displayPrefs.getLong("signalPostponementLowerAtMs",0L)>0L) "AP降下予約中（取消）" else "AP降下手順を開始"
        } else "AP 掲揚"
        b.btnSignalPostponement.isEnabled=apUp || canRaiseAp
        b.btnSignalPostponement.visibility=if(b.btnSignalPostponement.isEnabled) View.VISIBLE else View.GONE
        b.btnSignalNFlag.text=if(nUp) "N旗 降下" else "すべて中止 N旗"
        b.btnSignalNFlag.isEnabled=nUp || canRaiseN
        b.btnSignalNFlag.visibility=if(b.btnSignalNFlag.isEnabled) View.VISIBLE else View.GONE

        val lastFired=displayPrefs.getInt("signalLastFiredIndex",-1)
        if(running && active>lastFired) {
            for(index in (lastFired+1)..active) {
                if(index !in events.indices) continue
                val eventAt=startAt+events[index].secondsAfterStart*1000L
                if(now-eventAt in 0L..1500L) playSignalHorn(events[index].hornPulses)
            }
            displayPrefs.edit().putInt("signalLastFiredIndex",active).apply()
        }
        if(highlighted!=signalActiveIndex) {
            signalRows.forEachIndexed { rowIndex,row ->
                val eventIndex=signalRowEventIndices.getOrNull(rowIndex)
                val isHighlighted=eventIndex==highlighted
                row.setBackgroundColor(if(isHighlighted) 0xff75c879.toInt() else 0xffeeeeee.toInt())
                row.animate().cancel()
                row.alpha=if(isHighlighted && running) 0.78f else 1f
                if(isHighlighted && running) row.animate().alpha(1f).setDuration(180).start()
            }
            signalActiveIndex=highlighted
        }
    }

    private fun placeModeHeader(mode: Int) {
        val content = b.focusPanel.parent as LinearLayout
        val title = b.modeTitleRow
        b.tvModeTitle.gravity = if (mode <= 1) android.view.Gravity.CENTER else android.view.Gravity.END or android.view.Gravity.CENTER_VERTICAL
        val actionRow = b.topActionControls
        val topActions = if (mode <= 1) actionRow else title
        listOf(b.headerRecordingControls, b.btnCurrentWp).forEach { view ->
            (view.parent as? android.view.ViewGroup)?.removeView(view)
        }
        if (mode <= 1) {
            // Same ordering as iPhone: waypoint on the left, unit centered, record on the right.
            fun side(view: View, gravity: Int) = android.widget.FrameLayout(this).apply {
                addView(view, android.widget.FrameLayout.LayoutParams(-2, -2, gravity or android.view.Gravity.CENTER_VERTICAL))
            }
            actionRow.removeAllViews()
            actionRow.addView(side(b.btnCurrentWp, android.view.Gravity.START), LinearLayout.LayoutParams(0, -2, 1f))
            (b.tvSpeedPanelUnit.parent as? android.view.ViewGroup)?.removeView(b.tvSpeedPanelUnit)
            actionRow.addView(b.tvSpeedPanelUnit, LinearLayout.LayoutParams(-2, -2))
            b.tvSpeedPanelUnit.visibility = if (mode == 0) View.VISIBLE else View.GONE
            actionRow.addView(side(b.headerRecordingControls, android.view.Gravity.END), LinearLayout.LayoutParams(0, -2, 1f))
        } else {
            topActions.addView(b.headerRecordingControls)
            topActions.addView(b.btnCurrentWp)
        }
        val menuDestination = if (mode <= 1) b.trackingSummaryTop else title
        (b.btnFocusMenu.parent as? android.view.ViewGroup)?.removeView(b.btnFocusMenu)
        menuDestination.addView(b.btnFocusMenu)
        (title.parent as? android.view.ViewGroup)?.removeView(title)
        val targetIndex = content.indexOfChild(b.targetPanel)
        val insertAt = if (mode <= 1 && targetIndex >= 0) targetIndex + 1 else 0
        content.addView(title, insertAt.coerceIn(0, content.childCount))
    }
    private fun setDisplayMode(navigator:Boolean)=setDisplayMode(if(navigator) 1 else 0)
    private fun resizeImmersiveDashboard() {
        b.root.post {
            val viewportHeight=b.root.height
            if(viewportHeight<=0 || currentDisplayMode !in 2..3) return@post
            val density=resources.displayMetrics.density
            val available = viewportHeight - b.root.paddingTop - b.root.paddingBottom -
                b.modeTitleRow.height - (12 * density).toInt()
            if (currentDisplayMode == 3) {
                // Center the timer when it fits, but let wrapped text enlarge the
                // panel so its bottom controls remain reachable in the ScrollView.
                val minimum = available.coerceAtLeast(0)
                if (b.timerPanel.minimumHeight != minimum) b.timerPanel.minimumHeight = minimum
            } else {
                val height = available.coerceAtLeast(dp(240))
                val params = b.focusPanel.layoutParams
                if (params.height != height) {
                    params.height = height
                    b.focusPanel.layoutParams = params
                }
            }
        }
    }

    private fun resizeFullScreenMap() {
        if (!mapFullScreen) return
        val content = b.navigatorPanel.parent as LinearLayout
        val viewport = b.root.height - b.root.paddingTop - b.root.paddingBottom -
            content.paddingTop - content.paddingBottom
        if (viewport <= 0) return
        // Leave the map attribution visible and keep the same MapLibre instance.
        val attribution = b.navigatorPanel.getChildAt(1)
        val attributionHeight = attribution.measuredHeight.takeIf { it > 0 } ?: dp(14)
        val height = (viewport - attributionHeight).coerceAtLeast(dp(100))
        val params = b.mapContainer.layoutParams
        if (params.height != height) {
            params.height = height
            b.mapContainer.layoutParams = params
        }
    }

    private fun setMapFullScreen(enabled: Boolean) {
        if (enabled == mapFullScreen || (enabled && currentDisplayMode != 1)) return
        val content = b.navigatorPanel.parent as LinearLayout
        mapFullScreen = enabled
        mapFullScreenBackCallback.isEnabled = enabled
        mapPanel?.setFullScreen(enabled)
        if (enabled) {
            mapPreviousScrollY = b.root.scrollY
            mapHiddenVisibility.clear()
            for (index in 0 until content.childCount) {
                val view = content.getChildAt(index)
                if (view != b.navigatorPanel) {
                    mapHiddenVisibility[view] = view.visibility
                    view.visibility = View.GONE
                }
            }
            resizeFullScreenMap()
            b.root.post { if (mapFullScreen) b.root.scrollTo(0, 0) }
        } else {
            mapHiddenVisibility.forEach { (view, visibility) -> view.visibility = visibility }
            mapHiddenVisibility.clear()
            resizeNavigationDashboardToViewport()
            b.root.post { if (!mapFullScreen) b.root.scrollTo(0, mapPreviousScrollY) }
        }
    }

    private fun resizeNavigationDashboardToViewport() {
        b.root.post {
            if (mapFullScreen) { resizeFullScreenMap(); return@post }
            if (currentDisplayMode !in 0..1) return@post
            val density = resources.displayMetrics.density
            val viewport = b.root.height - b.root.paddingTop - b.root.paddingBottom
            if (viewport <= 0) return@post
            val fixed = b.topActionControls.height + b.modeTitleRow.height + (24 * density).toInt()
            val available = (viewport - fixed).coerceAtLeast((420 * density).toInt())
            val factor = available / 0.91f
            val mapSection = (factor * 0.39f).toInt()
            val targetHeight = (factor * 0.205f).toInt()
            val bottomHeight = (factor * 0.11f).toInt()
            val attributionHeight = b.navigatorPanel.getChildAt(1)?.measuredHeight
                ?.takeIf { it > 0 } ?: (14 * density).toInt()
            fun setHeight(view: android.view.View, height: Int) {
                val params = view.layoutParams
                if (params.height != height) {
                    params.height = height
                    view.layoutParams = params
                }
            }
            setHeight(b.speedPanel, mapSection)
            setHeight(b.mapContainer, (mapSection - attributionHeight).coerceAtLeast((100 * density).toInt()))
            setHeight(b.targetPanel, targetHeight)
            setHeight(b.instrumentDashboard, targetHeight)
            setHeight(b.bottomReadingsContainer, bottomHeight)
        }
    }

    private fun setDisplayMode(requestedMode:Int) {
        if (mapFullScreen) setMapFullScreen(false)
        val mode=requestedMode.coerceIn(0,5)
        val immersive=mode>=2
        val wasImmersive=currentDisplayMode>=2
        val content=b.focusPanel.parent as LinearLayout
        placeModeHeader(mode)
        if(immersive && !wasImmersive) {
            focusHiddenVisibility.clear()
            for(index in 1 until content.childCount) {
                val view=content.getChildAt(index)
                if(view!=b.focusPanel && view!=b.timerPanel) focusHiddenVisibility[view]=view.visibility
            }
        }
        if(!immersive && wasImmersive) {
            focusHiddenVisibility.forEach{(view,visibility)->view.visibility=visibility}
            focusHiddenVisibility.clear()
        }
        currentDisplayMode=mode
        val navigator=mode==1
        navigatorMode = navigator
        if (navigator && mapPanel == null) {
            mapPanel = NavigationMapPanel(this, b.mapContainer, { debug(it) }, { lat, lon -> showMapOperations(lat, lon) }, { setMapFullScreen(!mapFullScreen) }) { waypoint -> editWaypoint(waypoint) }
            mapPanel?.setDisplayOptions(displayPrefs.getBoolean("showWaypoints", true), displayPrefs.getBoolean("showCourse", true))
            mapPanel?.setWaypoints(waypoints, activeWaypoint, library.hiddenGroups)
            mapPanel?.setFeatures(library.features.filter { it.visible && it.group !in library.hiddenGroups },waypoints)
            updateMap()
            mapPanel?.resume()
        }
        b.speedPanel.visibility = if (navigator || immersive) android.view.View.GONE else android.view.View.VISIBLE
        b.navigatorPanel.visibility = if (navigator) android.view.View.VISIBLE else android.view.View.GONE
        b.tvModeTitle.text = when(mode) { 1 -> "ナビゲーション"; 2 -> "セーリング"; 3 -> "タイマー"; 4 -> "シグナル"; 5 -> "風・マーク記録"; else -> "スピードメーター" }
        b.modeTitleRow.visibility = android.view.View.VISIBLE
        b.topActionControls.visibility = if(mode<=1) android.view.View.VISIBLE else android.view.View.GONE
        b.tvStatus.visibility = android.view.View.GONE
        b.modeChooser.visibility = android.view.View.GONE
        b.headerRecordingControls.visibility = android.view.View.VISIBLE
        if(immersive) focusHiddenVisibility.keys.forEach{it.visibility=android.view.View.GONE}
        b.focusPanel.visibility=if(mode==2) android.view.View.VISIBLE else android.view.View.GONE
        b.timerPanel.visibility=if(mode==3) android.view.View.VISIBLE else android.view.View.GONE
        b.signalPanel.visibility=if(mode==4) android.view.View.VISIBLE else android.view.View.GONE
        if(mode in 2..3) resizeImmersiveDashboard()
        if (mode == 2 && BuildConfig.DEBUG && intent.getBooleanExtra("previewFocus", false)) {
            b.focusPanel.postDelayed({
                val reading = focusSog.layout
                if (reading != null && reading.lineCount == 1 && reading.getEllipsisCount(0) == 0 &&
                    reading.getLineEnd(0) >= focusSog.text.length &&
                    focusSog.paint.measureText(focusSog.text.toString()) <= focusSog.width - focusSog.totalPaddingLeft - focusSog.totalPaddingRight + 1f) {
                    debug("Focus preview reading fits: ${focusSog.text}")
                }
            }, 750)
        }
        if(mode<=1) resizeNavigationDashboardToViewport()
        b.btnSpeedMode.isEnabled = mode!=0
        b.btnNavigatorMode.isEnabled = mode!=1
        b.btnFocusMode.isEnabled=mode!=2
        b.btnTimerMode.isEnabled=mode!=3
        b.btnSignalMode.isEnabled=mode!=4
        b.btnFocusNorth.visibility=if(mode==2) android.view.View.VISIBLE else android.view.View.GONE
        b.btnFocusMenu.visibility=android.view.View.VISIBLE
        b.btnCurrentWp.visibility=if(mode==0 || mode==1) android.view.View.VISIBLE else android.view.View.GONE
        if (!BuildConfig.DEBUG || !intent.getBooleanExtra("previewWindMarkLog", false) || mode != 5) {
            displayPrefs.edit().putBoolean("navigator", navigator).putInt("displayMode", mode).apply()
        }
        updateNavigationUi()
        debug("Display mode=" + when(mode){0->"SPEEDOMETER";1->"NAVIGATOR";2->"FOCUS";3->"START_TIMER";4->"SIGNAL";else->"WIND_MARK_LOG"})
        if(mode==4) updateSignalUi()
        if(mode==5) b.root.post {
            if(currentDisplayMode==5 && !isFinishing && !isDestroyed) showWindMarkLog()
        }
    }

    private fun freshStartLineCoordinate(): StartLineCoordinate? {
        val lat = latestLat ?: return null
        val lon = latestLon ?: return null
        val ageMillis = android.os.SystemClock.elapsedRealtime() - latestFixAt
        val accuracy = latestAccuracyM ?: return null
        if (latestFixAt <= 0L || !accuracy.isFinite() || accuracy < 0 || ageMillis !in 0L..15_000L) return null
        return StartLineCoordinate(lat, lon).takeIf { it.isValid }
    }

    private fun captureStartLineEndpoint(kind:String) {
        val point = freshStartLineCoordinate() ?: return
        val lat = point.latitude
        val lon = point.longitude
        val prefix=if(kind=="outer") "startLine.outer" else "startLine.signal"
        displayPrefs.edit().putBoolean("${prefix}.set",true).putString("${prefix}.lat",lat.toString()).putString("${prefix}.lon",lon.toString()).apply()
        val label=if(kind=="outer") "アウターマーク" else "シグナルボート"
        saveStartLineWaypoint(kind, lat, lon)
        Toast.makeText(this,"${label}をナビのウェイポイントに追加しました",Toast.LENGTH_SHORT).show()
        updateStartTimerUi()
    }

    private fun saveStartLineWaypoint(kind:String, lat:Double, lon:Double) {
        val isOuter = kind == "outer"
        val name = if(isOuter) "アウターマーク" else "シグナルボート"
        val idKey = "startLine.${kind}.waypointId"
        val id = displayPrefs.getString(idKey, null) ?: java.util.UUID.randomUUID().toString()
        val group = mainWaypointFolder
        val waypoint = Waypoint(
            id = id,
            name = name,
            lat = lat,
            lon = lon,
            mark = if(isOuter) "ブイ" else "⛵",
            color = if(isOuter) "#FFAA00" else "#00C8D7",
            note = "スタートライン基準点",
            archiveMark = if(isOuter) "symbol:marine.buoy" else "symbol:sailboat.fill",
            group = group
        )
        val index = waypoints.indexOfFirst { it.id == id }
        if(index >= 0) {
            waypoints[index] = waypoint
            if(activeWaypoint?.id == id) activeWaypoint = waypoint
        } else {
            waypoints += waypoint
        }
        displayPrefs.edit().putString(idKey, id).apply()
        waypointStore.saveAll(waypoints)
        renderWaypointList()
        updateNavigationUi()
    }

    private fun toggleStartTimer() {
        val now=System.currentTimeMillis()
        val end=displayPrefs.getLong("startTimerEndAt",0L)
        val paused=displayPrefs.getLong("startTimerPausedSeconds",0L)
        if(end>now) {
            displayPrefs.edit().putLong("startTimerPausedSeconds",((end-now+999)/1000).coerceAtLeast(1)).remove("startTimerEndAt").apply()
        } else {
            val duration=if(paused>0) paused else listOf(1,3,5,10).getOrElse(b.startTimerPreset.selectedItemPosition){5}*60L
            displayPrefs.edit().putLong("startTimerEndAt",now+duration*1000).remove("startTimerPausedSeconds").apply()
        }
        updateStartTimerUi()
    }

    private fun resetStartTimerAndLine() {
        // Only reset the timer and its active line, not the saved waypoint IDs or library.
        displayPrefs.edit()
            .remove("startTimerEndAt")
            .remove("startTimerPausedSeconds")
            .remove("startLine.outer.set")
            .remove("startLine.outer.lat")
            .remove("startLine.outer.lon")
            .remove("startLine.signal.set")
            .remove("startLine.signal.lat")
            .remove("startLine.signal.lon")
            .apply()
        updateStartTimerUi()
    }

    private fun alignStartTimerToNearestMinute() {
        val now=System.currentTimeMillis()
        val end=displayPrefs.getLong("startTimerEndAt",0L)
        if(end<=now) return
        val remainingSeconds=(end-now)/1000.0
        val alignedSeconds=StartLineMath.alignRemainingToNearestMinute(remainingSeconds)
        displayPrefs.edit().putLong("startTimerEndAt",now+alignedSeconds*1000L).apply()
        updateStartTimerUi()
    }

    private fun updateStartTimerUi() {
        if(!::b.isInitialized) return
        val now=System.currentTimeMillis()
        val end=displayPrefs.getLong("startTimerEndAt",0L)
        val paused=displayPrefs.getLong("startTimerPausedSeconds",0L)
        val running=end>now
        val presetSeconds=listOf(1,3,5,10).getOrElse(displayPrefs.getInt("startTimerPreset",2)){5}*60.0
        val remaining=if(running) (end-now)/1000.0 else if(paused>0L) paused.toDouble() else presetSeconds
        val finished=end>0L && !running && paused<=0L
        b.tvStartCountdown.text=if(finished) "START!" else StartLineMath.countdown(remaining)
        b.btnAlignStartTimer.isEnabled=running
        b.tvStartCountdown.setTextColor(if(finished) Color.rgb(255,159,10) else Color.rgb(52,199,89))
        val selectedPreset = displayPrefs.getInt("startTimerPreset", 2).coerceIn(0, 3)
        for (index in 0 until b.startTimerPresetButtons.childCount) {
            val button = b.startTimerPresetButtons.getChildAt(index) as Button
            val selected = index == selectedPreset
            button.isSelected = selected
            val tint = if (selected) 0xff123a23.toInt() else 0xff29292b.toInt()
            if (button.tag != selected) {
                configurePhoneButton(button, tint, if (selected) 0xff64db89.toInt() else 0xffd1d1d6.toInt(), timerPill = true)
                button.tag = selected
            }
        }
        b.btnStartTimer.text=if(running) "一時停止" else if(paused>0) "再開" else "開始"
        fun endpoint(prefix:String):StartLineCoordinate? {
            if(!displayPrefs.getBoolean("${prefix}.set",false)) return null
            val lat=displayPrefs.getString("${prefix}.lat",null)?.toDoubleOrNull() ?: return null
            val lon=displayPrefs.getString("${prefix}.lon",null)?.toDoubleOrNull() ?: return null
            return StartLineCoordinate(lat,lon)
        }
        val outer=endpoint("startLine.outer"); val signal=endpoint("startLine.signal")
        b.tvOuterMark.text=if(outer==null) "アウターマーク：未設定" else "アウターマーク：%.5f, %.5f".format(outer.latitude,outer.longitude)
        b.tvSignalBoat.text=if(signal==null) "シグナルボート：未設定" else "シグナルボート：%.5f, %.5f".format(signal.latitude,signal.longitude)
        val fix = freshStartLineCoordinate()
        b.btnCaptureOuterMark.isEnabled = fix != null
        b.btnCaptureSignalBoat.isEnabled = fix != null
        val distance = fix?.let { StartLineMath.distanceMeters(it, outer, signal) }
        b.tvStartLineDistance.text = "スタートラインまで  " + StartLineMath.formatDistance(distance, metricUnits)
    }

    private fun rememberDisplayPosition() {
        val lat = latestLat ?: return
        val lon = latestLon ?: return
        displayPrefs.edit()
            .putString("lastDisplayLatitude", lat.toString())
            .putString("lastDisplayLongitude", lon.toString())
            .putLong("lastDisplayWallTime", System.currentTimeMillis())
            .putFloat("lastDisplayAccuracyM", (latestAccuracyM ?: -1.0).toFloat())
            .putFloat("lastDisplayAltitudeM", (latestAltitudeM ?: Double.NaN).toFloat())
            .apply()
    }

    // Keep the last known marker visible briefly while Android reacquires GPS.
    // A restored point is display-only: stale speed and heading are discarded.
    private fun restorePersistedDisplayPosition() {
        if (latestLat != null && latestLon != null) return
        val savedAt = displayPrefs.getLong("lastDisplayWallTime", 0L)
        val ageMs = System.currentTimeMillis() - savedAt
        if (savedAt <= 0L || !LocationPreviewPolicy.isPersistedDisplayAge(ageMs)) return
        val lat = displayPrefs.getString("lastDisplayLatitude", null)?.toDoubleOrNull() ?: return
        val lon = displayPrefs.getString("lastDisplayLongitude", null)?.toDoubleOrNull() ?: return
        if (!lat.isFinite() || lat !in -90.0..90.0 || !lon.isFinite() || lon !in -180.0..180.0) return

        latestLat = lat
        latestLon = lon
        latestFixAt = (android.os.SystemClock.elapsedRealtime() - ageMs).coerceAtLeast(1L)
        latestAccuracyM = displayPrefs.getFloat("lastDisplayAccuracyM", -1f).toDouble().takeIf { it >= 0.0 }
        latestAltitudeM = displayPrefs.getFloat("lastDisplayAltitudeM", Float.NaN).toDouble().takeIf { it.isFinite() }
        latestSpeedMps = null
        latestGpsBearing = null
        updateGpsQualityUi()
        updateMap()
        updateNavigationUi()
        debug("Restored cached map position ageMs=$ageMs; speed and heading cleared")
    }

    private fun updateMap() {
        val lat = latestLat ?: return
        val lon = latestLon ?: return
        mapPanel?.updateLocation(lat, lon, mapHeading(), recordTrack = false)
    }

    private fun hasLocationPermission():Boolean =
        ContextCompat.checkSelfPermission(this,Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(this,Manifest.permission.ACCESS_COARSE_LOCATION)==PackageManager.PERMISSION_GRANTED

    private fun acceptPreviewLocation(location:Location, allowCachedDisplay:Boolean=false) {
        val now=android.os.SystemClock.elapsedRealtime()
        val fixElapsed=location.elapsedRealtimeNanos/1_000_000L
        val ageMs=now-fixElapsed
        if(fixElapsed<=0L || !LocationPreviewPolicy.isUsableAge(ageMs,allowCachedDisplay) ||
            !location.latitude.isFinite() || !location.longitude.isFinite()) return
        if(latestFixAt>fixElapsed) return
        val cached=ageMs>LocationPreviewPolicy.FRESH_FIX_MAX_AGE_MS
        ZoneAlerts.check(this,location)
        latestLat=location.latitude;latestLon=location.longitude
        latestFixAt=fixElapsed
        latestAccuracyM=location.accuracy.toDouble().takeIf { location.hasAccuracy() && it.isFinite() && it>=0.0 }
        latestAltitudeM=location.altitude.takeIf { location.hasAltitude() && it.isFinite() }
        rememberDisplayPosition()
        latestSpeedMps=if(cached) null else GpsSpeedQuality.acceptedSpeedMps(
            if(location.hasSpeed()) location.speed.toDouble() else null,
            if(location.hasAccuracy()) location.accuracy.toDouble() else null,
            if(location.hasSpeedAccuracy()) location.speedAccuracyMetersPerSecond.toDouble() else null
        )
        latestGpsBearing=if(!cached && location.hasBearing()) location.bearing.toDouble() else null
        updateGpsQualityUi()
        updateMap();updateNavigationUi()
    }

    // Keep displaying valid low-accuracy fixes. The quality color warns when the estimate is weak.
    private fun startPreview() {
        if(!foregroundActive || previewListener!=null || !hasLocationPermission()) return
        val manager=getSystemService(LOCATION_SERVICE) as android.location.LocationManager
        val fine=ContextCompat.checkSelfPermission(this,Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED
        val providers=buildList {
            if(fine) add(android.location.LocationManager.GPS_PROVIDER)
            add(android.location.LocationManager.NETWORK_PROVIDER)
        }.distinct()
        val listener=object:android.location.LocationListener {
            override fun onLocationChanged(location:Location)=acceptPreviewLocation(location)
            override fun onProviderDisabled(provider:String) { debug("Location preview provider disabled: $provider") }
            override fun onProviderEnabled(provider:String) { debug("Location preview provider enabled: $provider") }
        }
        val now=android.os.SystemClock.elapsedRealtime()
        providers.mapNotNull { provider -> runCatching { manager.getLastKnownLocation(provider) }.getOrNull() }
            .filter {
                it.elapsedRealtimeNanos>0L &&
                    LocationPreviewPolicy.isUsableAge(now-it.elapsedRealtimeNanos/1_000_000L,allowCachedDisplay=true)
            }
            .maxByOrNull { it.elapsedRealtimeNanos }
            ?.let { acceptPreviewLocation(it,allowCachedDisplay=true) }
        restorePersistedDisplayPosition()
        var requested=false
        providers.forEach { provider ->
            val enabled=runCatching { manager.isProviderEnabled(provider) }.getOrDefault(false)
            if(enabled) runCatching {
                manager.requestLocationUpdates(provider,1000L,0f,listener,android.os.Looper.getMainLooper())
                requested=true
            }.onFailure { debug("Location preview $provider: ${it.message}") }
        }
        if(requested) {
            previewListener=listener
            debug("Location preview started providers=$providers")
        } else debug("No enabled location provider for preview")
    }

    private fun stopPreview() {
        previewListener?.let { listener -> (getSystemService(LOCATION_SERVICE) as android.location.LocationManager).removeUpdates(listener) }
        previewListener = null
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_LOCATION) {
            val fineGranted=ContextCompat.checkSelfPermission(this,Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED
            val granted=hasLocationPermission()
            if(granted) {
                startPreview()
                if(pendingStartAfterLocationPermission) {
                    if(fineGranted) ensureBackgroundLocationForRecording()
                    else {
                        pendingStartAfterLocationPermission=false
                        Toast.makeText(this,"GPS記録には正確な位置情報を許可してください",Toast.LENGTH_LONG).show()
                    }
                } else if(fineGranted && !hasBackgroundLocationPermission()) showBackgroundLocationPrompt(false)
            } else if(pendingStartAfterLocationPermission) {
                pendingStartAfterLocationPermission=false
                Toast.makeText(this,"位置情報が許可されていません。設定から許可してください",Toast.LENGTH_LONG).show()
            }
        } else if (requestCode == REQ_BACKGROUND_LOCATION) {
            if (hasBackgroundLocationPermission()) {
                if (pendingStartAfterLocationPermission) {
                    pendingStartAfterLocationPermission = false
                    startGpsLoggingWithPermission()
                }
            } else if (pendingStartAfterLocationPermission) {
                pendingStartAfterLocationPermission = false
                Toast.makeText(this, "常に許可が必要です。アプリ情報の位置情報設定から変更してください", Toast.LENGTH_LONG).show()
            }
        }
    }

    private fun freshMagneticHeading(): Double? {
        val age = android.os.SystemClock.elapsedRealtime() - magneticSampleAt
        if (!magneticHardwareAvailable || magneticSampleAt <= 0L || age !in 0L..15_000L || compassAccuracy == SensorManager.SENSOR_STATUS_UNRELIABLE) return null
        return magneticHeading
    }

    private fun headingReference(): HeadingReference.Reading? {
        val declination = latestLat?.let { lat -> latestLon?.let { lon ->
            GeomagneticField(lat.toFloat(), lon.toFloat(), 0f, System.currentTimeMillis()).declination.toDouble()
        } }
        return HeadingReference.resolve(preferGpsHeading, freshMagneticHeading(), declination, latestGpsBearing, latestSpeedMps)
    }

    private fun mapHeading(): Double? = headingReference()?.trueHeading

    override fun onDestroy() {
        windMarkDialog?.setOnDismissListener(null)
        windMarkDialog?.dismiss()
        windMarkDialog = null
        if (::updateChecker.isInitialized) updateChecker.close()
        mapPanel?.destroy()
        super.onDestroy()
    }

    private fun setupSpinners() {
        b.headingSelector.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_dropdown_item, listOf("磁気コンパスで追従", "GPS進行方位で追従"))
        b.headingSelector.setSelection(if (preferGpsHeading) 1 else 0)
        b.headingSelector.onItemSelectedListener = object : android.widget.AdapterView.OnItemSelectedListener {
            override fun onNothingSelected(parent: android.widget.AdapterView<*>?) {}
            override fun onItemSelected(parent: android.widget.AdapterView<*>?, view: android.view.View?, position: Int, id: Long) {
                preferGpsHeading = position == 1
                updateNavigationUi(); updateMap()
                debug("Heading preference=" + if (preferGpsHeading) "GPS" else "MAG")
            }
        }
        b.unitSelector.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_dropdown_item, listOf("knot / nm", "km/h / m・km"))
        b.unitSelector.setSelection(if (metricUnits) 1 else 0)
        b.unitSelector.onItemSelectedListener = object : android.widget.AdapterView.OnItemSelectedListener {
            override fun onNothingSelected(parent: android.widget.AdapterView<*>?) {}
            override fun onItemSelected(parent: android.widget.AdapterView<*>?, view: android.view.View?, position: Int, id: Long) {
                metricUnits = position == 1
                updateNavigationUi()
                debug("Units metric=$metricUnits")
            }
        }
        b.spLatDir.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_dropdown_item, listOf("N", "S"))
        b.spLonDir.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_dropdown_item, listOf("E", "W"))
    }

    private fun setupButtons() {
        b.btnStart.setOnClickListener { startGpsLogging(newTrack = !recordingPaused && !running) }
        b.btnStop.setOnClickListener { stopGpsLogging() }
        b.btnRecordStart.setOnClickListener { startGpsLogging(newTrack = true) }
        b.btnRecordPause.setOnClickListener { pauseGpsLogging() }
        b.btnRecordResume.setOnClickListener { resumeGpsLogging() }
        b.btnRecordStop.setOnClickListener { stopGpsLogging() }
        if (BuildConfig.DEBUG) listOf(
            b.btnRecordStart to "record-start", b.btnRecordPause to "record-pause",
            b.btnRecordResume to "record-resume", b.btnRecordStop to "record-stop"
        ).forEach { (control, label) -> control.doOnLayoutForPreview(label) }
        b.btnExport.setOnClickListener { exportGpx() }
        b.btnClearTrack.setOnClickListener { clearTrack() }
        b.btnAddWp.setOnClickListener { addWaypointFromInputs() }
        b.btnWpAppearance.setOnClickListener { chooseDraftAppearance() }
        b.btnCurrentWp.setOnClickListener { addCurrentLocationWaypoint() }

        b.btnRelativeMode.setOnClickListener {
            displayPrefs.edit().putString("compassCenterMode", "relative").apply()
            b.instrumentView.mode = InstrumentView.Mode.RELATIVE
            updateNavigationUi()
            debug("Instrument mode=RELATIVE")
        }
        b.btnAbsoluteMode.setOnClickListener {
            displayPrefs.edit().putString("compassCenterMode", "absolute").apply()
            b.instrumentView.mode = InstrumentView.Mode.ABSOLUTE
            updateNavigationUi()
            debug("Instrument mode=ABSOLUTE")
        }
    }

    private fun setupSensors() {
        sensorManager = getSystemService(SENSOR_SERVICE) as SensorManager
        magneticHardwareAvailable = sensorManager.getDefaultSensor(Sensor.TYPE_MAGNETIC_FIELD) != null
        val geomagneticRotation = sensorManager.getDefaultSensor(Sensor.TYPE_GEOMAGNETIC_ROTATION_VECTOR)
        val fusedRotation = sensorManager.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
        rotationSensorType = (geomagneticRotation ?: fusedRotation)?.type
        rotationVectorAvailable = magneticHardwareAvailable && rotationSensorType != null
        if (!magneticHardwareAvailable || (!rotationVectorAvailable && sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) == null)) {
            debug("Magnetic compass sensors not available")
        }
    }

    private fun requestNeededPermissions() {
        val fineGranted = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (!fineGranted) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
                REQ_LOCATION
            )
        } else if (!hasBackgroundLocationPermission() && !backgroundPermissionPromptShownThisSession) {
            showBackgroundLocationPrompt(false)
        }
        if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_NOTIFICATIONS)
        }
    }

    private fun startGpsLogging(newTrack: Boolean = false) {
        pendingNewTrack = newTrack
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            pendingStartAfterLocationPermission = true
            requestNeededPermissions()
            return
        }
        ensureBackgroundLocationForRecording()
    }

    private fun hasBackgroundLocationPermission(): Boolean =
        Build.VERSION.SDK_INT < 29 || ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_BACKGROUND_LOCATION) == PackageManager.PERMISSION_GRANTED

    private fun ensureBackgroundLocationForRecording() {
        if (hasBackgroundLocationPermission()) {
            pendingStartAfterLocationPermission = false
            startGpsLoggingWithPermission()
        } else {
            pendingStartAfterLocationPermission = true
            showBackgroundLocationPrompt(true)
        }
    }

    private fun showBackgroundLocationPrompt(forRecording: Boolean) {
        if (isFinishing || isDestroyed) return
        backgroundPermissionPromptShownThisSession = true
        androidx.appcompat.app.AlertDialog.Builder(this)
            .setTitle("位置情報を常に許可")
            .setMessage("画面を消した後も航跡を記録し続けるには、位置情報を「常に許可」にしてください。Androidの仕様により、この説明の後に許可画面が開きます。")
            .setNegativeButton(if (forRecording) "記録しない" else "あとで") { _, _ ->
                if (forRecording) pendingStartAfterLocationPermission = false
            }
            .setPositiveButton("許可方法を開く") { _, _ ->
                if (Build.VERSION.SDK_INT == 29) {
                    ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION), REQ_BACKGROUND_LOCATION)
                } else if (Build.VERSION.SDK_INT >= 30) {
                    runCatching {
                        startActivity(Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                            data = android.net.Uri.fromParts("package", packageName, null)
                        })
                    }.onFailure { Toast.makeText(this, "アプリ情報を開けませんでした", Toast.LENGTH_LONG).show() }
                }
            }
            .show()
    }

    private fun startGpsLoggingWithPermission() {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) return
        val newTrack = pendingNewTrack
        val intent = Intent(this, GpsLoggingService::class.java).setAction(GpsLoggingService.ACTION_START)
            .putExtra(GpsLoggingService.EXTRA_NEW_TRACK, newTrack)
        ContextCompat.startForegroundService(this, intent)
        pendingNewTrack = false
        if (newTrack) { pointCount = 0; gpsGapSeconds = 0; mapPanel?.clearTrack() }
        running = true
        recordingPaused = false
        updateStatusUi()
        debug("Start GPS logging requested")
    }

    private fun pauseGpsLogging() {
        if (!running) return
        startService(Intent(this, GpsLoggingService::class.java).setAction(GpsLoggingService.ACTION_PAUSE))
        running=false
        recordingPaused=true
        updateStatusUi()
    }

    private fun resumeGpsLogging() {
        if (!recordingPaused) return
        startGpsLogging()
    }

    private fun stopGpsLogging() {
        startService(Intent(this, GpsLoggingService::class.java).setAction(GpsLoggingService.ACTION_STOP))
        running = false
        recordingPaused = false
        updateStatusUi()
        debug("Stop GPS logging requested")
    }

    private fun updateStatusUi() {
        mapPanel?.setTrackRecording(running)
        val status=when { running -> "記録中"; recordingPaused -> "一時停止"; else -> "停止中" }
        b.tvRecordingIndicator.text = when { running -> "● 記録中"; recordingPaused -> "Ⅱ 一時停止"; else -> "○ 停止中" }
        b.tvRecordingIndicator.setTextColor(when { running -> Color.rgb(0,255,56); recordingPaused -> Color.rgb(255,170,0); else -> Color.LTGRAY })
        b.tvStatus.text = "状態：$status / 保存点数：$pointCount" + if(gpsGapSeconds>0) " / GPS欠落あり（最大${gpsGapSeconds}秒）" else ""
        b.tvStatus.setTextColor(if (gpsGapSeconds>0) Color.YELLOW else if (running) Color.rgb(0, 255, 56) else Color.WHITE)
        b.btnStart.text=if(recordingPaused) "記録再開" else "記録開始"
        b.btnStart.visibility = if (running) android.view.View.GONE else android.view.View.VISIBLE
        b.btnStop.visibility = if (running || recordingPaused) android.view.View.VISIBLE else android.view.View.GONE
        b.btnStart.isEnabled = !running
        b.btnStop.isEnabled = running || recordingPaused
        b.btnRecordStart.visibility=if(!running && !recordingPaused) android.view.View.VISIBLE else android.view.View.GONE
        b.btnRecordPause.visibility=if(running) android.view.View.VISIBLE else android.view.View.GONE
        b.btnRecordResume.visibility=if(recordingPaused) android.view.View.VISIBLE else android.view.View.GONE
        b.btnRecordStop.visibility=if(running || recordingPaused) android.view.View.VISIBLE else android.view.View.GONE
    }

    private fun gpsQualityColor():Int {
        val age=(android.os.SystemClock.elapsedRealtime()-latestFixAt)/1000.0
        return when {
            latestFixAt<=0L || age !in 0.0..15.0 -> Color.RED
            latestAccuracyM==null -> Color.YELLOW
            latestAccuracyM!!<=15.0 -> Color.rgb(48,209,88)
            latestAccuracyM!!<=50.0 -> Color.YELLOW
            else -> Color.RED
        }
    }

    private fun updateGpsQualityUi() {
        if(!::b.isInitialized) return
        val age=(android.os.SystemClock.elapsedRealtime()-latestFixAt)/1000.0
        val recent=latestFixAt>0 && age in 0.0..15.0
        val color=gpsQualityColor()
        b.tvGpsIndicator.text=if(recent) "●\nGPS" else "○\nGPS"
        b.tvGpsIndicator.setTextColor(color)
        b.tvGpsInfo.setTextColor(Color.LTGRAY)
        b.tvPosition.setTextColor(if(latestLat!=null && latestLon!=null) Color.WHITE else Color.LTGRAY)
        val accuracy=latestAccuracyM?.let { "精度 ±%.0f m".format(java.util.Locale.US,it) } ?: "精度不明"
        val altitude=latestAltitudeM?.let { "高度 %.0f m".format(java.util.Locale.US,it) } ?: "高度 --"
        b.tvGpsInfo.text=if(latestLat!=null && latestLon!=null) "現在位置\\n$accuracy\\n$altitude" else "GPS\\n受信待ち"
    }

    private fun updateRecordingDashboard() {
        if (!::b.isInitialized) return
        val counter = getSharedPreferences("tripCounter", MODE_PRIVATE)
        val seconds = (counter.getString("seconds", "0")?.toDoubleOrNull() ?: 0.0).coerceAtLeast(0.0).toLong()
        val meters = (counter.getString("distance", "0")?.toDoubleOrNull() ?: 0.0).coerceAtLeast(0.0)
        val hours = seconds / 3600
        val minutes = (seconds / 60) % 60
        val remaining = seconds % 60
        b.tvRecordingElapsed.text = "%02d:%02d:%02d".format(java.util.Locale.ROOT, hours, minutes, remaining)
        val trackedDistance = if (metricUnits) meters / 1000.0 else meters / 1852.0
        b.tvRecordingDistance.text = if (metricUnits) "%.2f km".format(java.util.Locale.US, trackedDistance) else "%.2f nm".format(java.util.Locale.US, trackedDistance)
        updateGpsQualityUi()
        b.tvAltitude.text = latestAltitudeM?.let { "%.0f".format(java.util.Locale.US, it) } ?: "--"
        val speed = latestSpeedMps?.takeIf { it.isFinite() && it > 0.25 }
        b.tvPaceUnit.text = if (metricUnits) "ペース / km" else "ペース / 海里"
        b.tvPace.text = speed?.let {
            val paceSeconds = ((if (metricUnits) 1000.0 else 1852.0) / it).toLong().coerceAtLeast(0)
            "%02d:%02d:%02d".format(java.util.Locale.ROOT, paceSeconds / 3600, paceSeconds / 60 % 60, paceSeconds % 60)
        } ?: "--"
    }

    private fun setEteDisplay(label: String, value: String) {
        val content = android.text.SpannableString("$label\n$value")
        content.setSpan(android.text.style.RelativeSizeSpan(1.3f), label.length + 1, content.length, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        b.tvEte.text = content
    }

    private fun updateNavigationUi() {
        updateRecordingDashboard()
        if(currentDisplayMode==3) updateStartTimerUi()
        val threshold = (displayPrefs.getString("zeroSpeedThreshold","0")?.toDoubleOrNull() ?: 0.0) / NavigationUtils.MPS_TO_KT
        val displaySample = if (BuildConfig.DEBUG && intent.hasExtra("paritySpeedMps")) {
            intent.getStringExtra("paritySpeedMps")?.toDoubleOrNull()
        } else latestSpeedMps
        val speedText = InstrumentSettings.speedText(displaySample, metricUnits, threshold)
        val unit = if (metricUnits) "km/h" else "knot"
        b.tvSpeedUnit.text = "SOG · $unit"
        b.tvSpeedPanelUnit.text = unit
        b.tvSog.text = speedText
        b.tvLargeSpeed.largeDecimal = displayPrefs.getBoolean("largeDecimal",true)
        b.tvLargeSpeed.displayText = if (BuildConfig.DEBUG && intent.hasExtra("previewSpeed")) {
            InstrumentSettings.formatSpeed(intent.getStringExtra("previewSpeed")?.toDoubleOrNull())
        } else speedText
        b.tvPosition.text = if (latestLat != null && latestLon != null)
            "${displayCoordinate(latestLat!!, true)}\n${displayCoordinate(latestLon!!, false)}"
            else "現在地：GPS受信待ち"
        b.tvPosition.setTextColor(if(latestLat!=null && latestLon!=null) Color.WHITE else Color.LTGRAY)
        val reference = headingReference()
        val heading = reference?.heading
        val magneticUnavailable = (preferGpsHeading.not() || displayPrefs.getBoolean("instrumentMagnetic", false)) && freshMagneticHeading() == null
        val source = if (magneticUnavailable) "磁気コンパス利用不可" else if (reference == null) "方位未取得" else if (reference.magnetic) "磁気コンパス（MAG）" else "GPS対地針路（COG）"
        b.tvCog.text = heading?.let { "${NavigationUtils.normalize360(it).roundToInt() % 360}°" } ?: "--°"
        b.tvHeadingSource.text = source
        b.tvHeadingSource.setTextColor(if(magneticUnavailable) Color.RED else Color.LTGRAY)

        val age=(android.os.SystemClock.elapsedRealtime()-latestFixAt)/1000.0
        val fresh=latestFixAt>0 && age in 0.0..15.0
        val preview=BuildConfig.DEBUG && intent.getBooleanExtra("previewFocus",false)
        val useMagnetic=displayPrefs.getBoolean("instrumentMagnetic",false)
        val instrumentCompass=if(preview) 218.0 else freshMagneticHeading()
        val declination=if(preview) -8.0 else if(latestLat!=null && latestLon!=null) GeomagneticField(latestLat!!.toFloat(),latestLon!!.toFloat(),0f,System.currentTimeMillis()).declination.toDouble() else null
        val instrumentCourse=if(preview) 82.0 else InstrumentSettings.course(latestGpsBearing,latestSpeedMps,age)
        val instrumentSpeed=if(preview) 3.0 else if(fresh) latestSpeedMps else null
        val instrumentReading=InstrumentHeading.resolve(instrumentCourse,instrumentSpeed,instrumentCompass,declination,useMagnetic)
        val instrumentHeading=instrumentReading?.value
        val bottomTape = displayPrefs.getString("bottomCompassStyle","coordinates") == "numericTape"
        b.bottomPositionReadings.visibility = if(bottomTape) android.view.View.GONE else android.view.View.VISIBLE
        b.bottomCompassTape.visibility = if(bottomTape) android.view.View.VISIBLE else android.view.View.GONE
        b.bottomCompassTape.setReading(instrumentHeading, if(useMagnetic && instrumentCompass==null) "磁気コンパス利用不可" else if(useMagnetic) "磁気コンパス" else "GPS進行方位")
        b.instrumentView.mode = if(displayPrefs.getString("compassCenterMode","absolute")=="relative") InstrumentView.Mode.RELATIVE else InstrumentView.Mode.ABSOLUTE
        if(::focusSog.isInitialized) {
            val label=(focusSog.parent as LinearLayout).getChildAt(0) as TextView;label.text="SOG / $unit"
            focusSog.text = if (preview) "12.3" else if (fresh) speedText else "—"
            val targetDisplaySpeed=displayPrefs.getFloat("sailingSpeedTargetKnots",5f).toDouble()*(if(metricUnits) 1.852 else 1.0)
            val speedBand=SailingSpeedIndicator.resolve(
                focusSog.text.toString().toDoubleOrNull(),
                targetDisplaySpeed,
                displayPrefs.getBoolean("sailingSpeedHighlightEnabled",false)
            )
            focusSog.setTextColor(when(speedBand) {
                SailingSpeedBand.BELOW_TARGET -> Color.YELLOW
                SailingSpeedBand.APPROXIMATELY_TARGET -> Color.WHITE
                SailingSpeedBand.ABOVE_TARGET -> Color.GREEN
                SailingSpeedBand.UNAVAILABLE -> Color.WHITE
            })
            b.btnFocusNorth.text=if(useMagnetic) "磁北" else "真北"
            val reading=instrumentReading
            ((focusCog.parent as LinearLayout).getChildAt(0) as TextView).text=(if(reading?.compass==true) "コンパス方位" else "COG")+(if(useMagnetic) "（磁北）" else "（真北）")
            focusCog.text=reading?.value?.let{"${it.roundToInt()%360}°"} ?: "—"
            val target=activeWaypoint
            val targetBearing=if(preview) 144.0 else if(fresh && target!=null && latestLat!=null && latestLon!=null && NavigationUtils.distanceMeters(latestLat!!,latestLon!!,target.lat,target.lon)>1)
                NavigationUtils.bearingDegrees(latestLat!!,latestLon!!,target.lat,target.lon) else null
            ((focusBearing.parent as LinearLayout).getChildAt(0) as TextView).text="目標方位"+(if(useMagnetic) "（磁北）" else "（真北）")
            val targetDisplayBearing=InstrumentHeading.bearing(targetBearing,useMagnetic,declination)
            focusBearing.text=targetDisplayBearing?.let{"${it.roundToInt()%360}°"} ?: "—"
            val relativeTarget=targetDisplayBearing?.let { absolute -> reading?.value?.let { NavigationUtils.normalize360(absolute-it) } }
            smoothedFocusRelativeAngle=relativeTarget?.let { InstrumentHeading.smooth(smoothedFocusRelativeAngle,it) }
            val displayedRelativeTarget=smoothedFocusRelativeAngle
            focusBearingRelative.text=displayedRelativeTarget?.let { "${NavigationUtils.relativeText(it)} · ${NavigationUtils.relativeClock(it)}" } ?: "—° · —時方向"
            ((focusDistance.parent as LinearLayout).getChildAt(0) as TextView).text="目標距離（${if(metricUnits) "km" else "nm"}）"
            focusDistance.text=if(preview) "1.42" else if(target!=null && latestLat!=null && latestLon!=null) {
                val meters=NavigationUtils.distanceMeters(latestLat!!,latestLon!!,target.lat,target.lon)
                if(metricUnits) "%.2f".format(meters/1000.0) else "%.2f".format(meters/1852.0)
            } else "—"
        }
        val wp = activeWaypoint
        setEteDisplay("目標, ETE", "--:--:--")
        val lat = latestLat
        val lon = latestLon
        if (wp == null || lat == null || lon == null) {
            b.tvDistance.text = if (metricUnits) "-- m/km" else "-- nm"
            b.tvDistanceSub.text = "-- m"
            b.tvClock.text = "—時方向"
            b.tvWpName.text = wp?.name ?: "未設定"
            b.tvWpCoords.text = wp?.let { "${displayCoordinate(it.lat,true)}\n${displayCoordinate(it.lon,false)}" } ?: "--"
            b.instrumentView.update(null, null, instrumentHeading, useMagnetic)
            return
        }

        val distanceM = NavigationUtils.distanceMeters(lat, lon, wp.lat, wp.lon)
        val bearing = NavigationUtils.bearingDegrees(lat, lon, wp.lat, wp.lon)
        val estimateSpeed=if(displayPrefs.getBoolean("arrivalUsesAverage",false)) tripAverageSpeed() else latestSpeedMps
        val eta=displayPrefs.getBoolean("showETA",false)
        setEteDisplay(if(eta) "目標, ETA" else "目標, ETE", InstrumentSettings.arrival(distanceM,estimateSpeed,System.currentTimeMillis(),eta,displayPrefs.getBoolean("twelveHourClock",false)))
        b.tvDistance.text = DisplayNavigation.distance(distanceM, metricUnits)
        b.tvDistanceSub.text = ""
        b.tvWpName.text = wp.name
        b.tvWpCoords.text = "${displayCoordinate(wp.lat,true)}\n${displayCoordinate(wp.lon,false)}"

        val targetReferenceBearing=InstrumentHeading.bearing(bearing,useMagnetic,declination)
        if (instrumentHeading != null && targetReferenceBearing != null) {
            val relative = HeadingReference.relative(targetReferenceBearing, instrumentHeading)
            val displayBearing = NavigationUtils.normalize360(instrumentHeading + relative)
            val now = android.os.SystemClock.uptimeMillis()
            if (now - latestHeadingLogAt >= 500) {
                latestHeadingLogAt = now
                debug("Nav instrument=$instrumentHeading magnetic=$useMagnetic target=$displayBearing relative=$relative")
            }
            b.tvClock.text = NavigationUtils.relativeClock(relative)
            b.instrumentView.update(relative, displayBearing, instrumentHeading, useMagnetic)
        } else {
            b.tvClock.text = "—時方向"
            b.instrumentView.update(null, null, instrumentHeading, useMagnetic)
        }
    }

    private fun addWaypointFromInputs() {
        val latDeg = b.etLatDeg.text.toString().toIntOrNull()
        val latMin = b.etLatMin.text.toString().toDoubleOrNull()
        val lonDeg = b.etLonDeg.text.toString().toIntOrNull()
        val lonMin = b.etLonMin.text.toString().toDoubleOrNull()
        if (latDeg == null || latMin == null || lonDeg == null || lonMin == null) {
            Toast.makeText(this, "度・分を入力してください", Toast.LENGTH_LONG).show()
            return
        }
        val lat = NavigationUtils.dmToDecimal(latDeg, latMin, b.spLatDir.selectedItem.toString(), true)
        val lon = NavigationUtils.dmToDecimal(lonDeg, lonMin, b.spLonDir.selectedItem.toString(), false)
        if (lat == null || lon == null) {
            Toast.makeText(this, "正しい度分式座標を入力してください", Toast.LENGTH_LONG).show()
            return
        }
        val name = b.etWpName.text.toString().trim().ifEmpty { "Waypoint ${waypoints.size + 1}" }
        val wp = Waypoint(name = name, lat = lat, lon = lon, mark = draftMark, color = draftColor, group = mainWaypointFolder)
        waypoints += wp
        val shouldConfirm = pendingNavigation
        pendingNavigation = false
        if (!shouldConfirm) activeWaypoint = wp
        waypointStore.saveAll(waypoints)
        if (!shouldConfirm) waypointStore.setActiveId(wp.id)
        clearWaypointInputs()
        renderWaypointList()
        updateNavigationUi()
        if (shouldConfirm) confirmTarget(wp)
        debug("WP added $name ${NavigationUtils.formatDm(lat, true)} ${NavigationUtils.formatDm(lon, false)}")
    }

    private fun cancelQuickLocation() {
        quickLocationListener?.let { listener ->
            (getSystemService(LOCATION_SERVICE) as android.location.LocationManager).removeUpdates(listener)
        }
        quickLocationListener = null
        b.btnCurrentWp.isEnabled = true
    }

    private fun addCurrentLocationWaypoint() {
        if (quickLocationListener != null) return
        val lat = latestLat
        val lon = latestLon
        if (lat != null && lon != null && android.os.SystemClock.elapsedRealtime() - latestFixAt < 30000) {
            saveCurrentLocationWaypoint(lat, lon)
            return
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            requestNeededPermissions()
            Toast.makeText(this, "位置情報を許可してから現在地WPを押してください", Toast.LENGTH_LONG).show()
            return
        }
        val manager = getSystemService(LOCATION_SERVICE) as android.location.LocationManager
        if (!manager.isProviderEnabled(android.location.LocationManager.GPS_PROVIDER)) {
            Toast.makeText(this, "端末の位置情報をONにしてください", Toast.LENGTH_LONG).show()
            return
        }
        val listener = object : android.location.LocationListener {
            override fun onLocationChanged(point: Location) {
                if (quickLocationListener !== this || point.accuracy < 0 ||
                    (android.os.SystemClock.elapsedRealtimeNanos() - point.elapsedRealtimeNanos) > 30_000_000_000L) return
                cancelQuickLocation()
                latestLat = point.latitude; latestLon = point.longitude
                latestFixAt = android.os.SystemClock.elapsedRealtime()
                latestAccuracyM = point.accuracy.toDouble().takeIf { point.hasAccuracy() && it.isFinite() && it>=0.0 }
                latestAltitudeM = point.altitude.takeIf { point.hasAltitude() && it.isFinite() }
                latestSpeedMps = if (point.hasSpeed()) point.speed.toDouble() else null
                latestGpsBearing = if (point.hasBearing()) point.bearing.toDouble() else null
                updateGpsQualityUi()
                mapPanel?.updateLocation(point.latitude, point.longitude, mapHeading(), recordTrack = false)
                saveCurrentLocationWaypoint(point.latitude, point.longitude)
            }
            override fun onProviderEnabled(provider: String) {}
            override fun onProviderDisabled(provider: String) { cancelQuickLocation() }
            @Deprecated("Deprecated in Android")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
        }
        quickLocationListener = listener
        b.btnCurrentWp.isEnabled = false
        Toast.makeText(this, "現在地を取得しています", Toast.LENGTH_SHORT).show()
        try {
            manager.requestLocationUpdates(android.location.LocationManager.GPS_PROVIDER, 0L, 0f, listener, android.os.Looper.getMainLooper())
            uiHandler.postDelayed({
                if (quickLocationListener === listener) {
                    cancelQuickLocation()
                    Toast.makeText(this, "現在地を取得できません。屋外で再試行してください", Toast.LENGTH_LONG).show()
                }
            }, 20000)
        } catch (error: Exception) {
            cancelQuickLocation(); debug("Quick waypoint location error: ${error.message}")
        }
    }

    private var draftMark = "●"
    private var draftColor = "#FFAA00"
    private fun chooseDraftAppearance() {
        WaypointAppearanceDialog.show(this, draftMark, draftColor) { mark, color ->
            draftMark = mark; draftColor = color
            b.btnWpAppearance.text = "$mark マーク・色を選ぶ"
            b.btnWpAppearance.setTextColor(runCatching { Color.parseColor(color) }.getOrDefault(Color.WHITE))
        }
    }

    private var pendingNavigation = false
    private fun updateDefaultFolderSetting() {
        b.btnDefaultWaypointFolder.text = "デフォルトの保存先：$mainWaypointFolder ★デフォルト"
        b.btnDefaultWaypointFolder.setOnClickListener {
            val folders = waypointFolders
            androidx.appcompat.app.AlertDialog.Builder(this)
                .setTitle("デフォルトの保存先")
                .setSingleChoiceItems(folders.map { it + if (it == mainWaypointFolder) " ★デフォルト" else "" }.toTypedArray(), folders.indexOf(mainWaypointFolder)) { dialog, index ->
                    displayPrefs.edit().putString("mainWaypointFolder", folders[index]).apply()
                    renderWaypointList()
                    updateDefaultFolderSetting()
                    Toast.makeText(this, "新規ポイントの保存先：${folders[index]}", Toast.LENGTH_SHORT).show()
                    dialog.dismiss()
                }
                .setNegativeButton("キャンセル", null).show()
        }
    }
    private fun displayCoordinate(value:Double,isLat:Boolean)=InstrumentSettings.coordinate(value,isLat,displayPrefs.getString("coordinateFormat","dm") ?: "dm")
    private fun tripAverageSpeed():Double? {
        val counter=getSharedPreferences("tripCounter",MODE_PRIVATE)
        val duration=counter.getString("seconds","0")?.toDoubleOrNull() ?: 0.0
        val distance=counter.getString("distance","0")?.toDoubleOrNull() ?: 0.0
        return if(duration>0) distance/duration else null
    }
    private fun showSettings() {
        DetailedSettings(this,library,waypointFolders,mainWaypointFolder,b.tvGpsInfo.text.toString(), {
            if (mapPanel == null) setDisplayMode(1)
            mapPanel?.openOfflineMapSettings()
        }, { mode -> setDisplayMode(mode) }) {
            if(displayPrefs.getBoolean("keepScreenAwake",false)) window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            else window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            mapPanel?.setDisplayOptions(displayPrefs.getBoolean("showWaypoints",true),displayPrefs.getBoolean("showCourse",true))
            mapPanel?.setMapStyle(displayPrefs.getString("mapStyle", OpenFreeMapConfig.DEFAULT_STYLE) ?: OpenFreeMapConfig.DEFAULT_STYLE)
            updateDefaultFolderSetting();renderWaypointList();updateNavigationUi()
        }.show()
    }
    private fun showWaypointInputs() {
        updateDefaultFolderSetting()
        b.settingsPanel.visibility = android.view.View.VISIBLE
        b.root.post { (b.root as android.widget.ScrollView).smoothScrollTo(0, b.settingsPanel.top) }
    }
    private fun showActionPanel(title: String, actions: List<Pair<String, () -> Unit>>, closeLabel: String = "閉じる", leftColumnCount: Int? = null) {
        val dialog = com.google.android.material.bottomsheet.BottomSheetDialog(this)
        val column = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(12,12,12,12); setBackgroundColor(Color.rgb(15,15,15)) }
        column.addView(TextView(this).apply { text = title; textSize = 17f; setTextColor(Color.WHITE); setPadding(8,8,8,12) })
        val grid = android.widget.GridLayout(this).apply { columnCount = 2 }
        (actions + (closeLabel to {})).forEachIndexed { index, (label, action) ->
            val button = Button(this).apply {
                text = label; textSize = 14f; setTextColor(Color.WHITE); isAllCaps = false; minHeight = (76*resources.displayMetrics.density).toInt(); maxLines = 3; gravity = android.view.Gravity.CENTER; setPadding(8,8,8,8)
                background = android.graphics.drawable.GradientDrawable().apply { setColor(Color.rgb(40,40,40)); setStroke(2,Color.rgb(255,170,0)); cornerRadius = 8f }
                layoutParams = android.widget.GridLayout.LayoutParams().apply {
                    width = 0
                    height = android.view.ViewGroup.LayoutParams.WRAP_CONTENT
                    val split = leftColumnCount?.coerceIn(0, actions.size) 
                    if (split != null) {
                        columnSpec = android.widget.GridLayout.spec(if (index < split) 0 else 1, 1f)
                        rowSpec = android.widget.GridLayout.spec(if (index < split) index else index - split)
                    } else {
                        columnSpec = android.widget.GridLayout.spec(android.widget.GridLayout.UNDEFINED,1f)
                    }
                    setMargins(4,4,4,4)
                }
                setOnClickListener { dialog.dismiss(); action() }
            }
            grid.addView(button)
            if (BuildConfig.DEBUG) button.viewTreeObserver.addOnGlobalLayoutListener {
                val xy=IntArray(2);button.getLocationOnScreen(xy)
                android.util.Log.d("SailingUiBounds", "ACTION label=$label bounds=${xy[0]},${xy[1]},${xy[0]+button.width},${xy[1]+button.height}")
            }
            if (BuildConfig.DEBUG && label == "ここにウェイポイントを作成") button.viewTreeObserver.addOnGlobalLayoutListener {
                val xy=IntArray(2);button.getLocationOnScreen(xy)
                android.util.Log.d("SailingUiBounds", "MAPOPS create=${xy[0]},${xy[1]},${xy[0]+button.width},${xy[1]+button.height}")
            }
        }
        column.addView(grid)
        dialog.setContentView(android.widget.ScrollView(this).apply { addView(column) }); dialog.show()
        dialog.behavior.state = com.google.android.material.bottomsheet.BottomSheetBehavior.STATE_EXPANDED
    }
    private fun showPhoneMapPanel(
        title: String,
        subtitle: String,
        actions: List<Pair<String, () -> Unit>>
    ) {
        val dialog = com.google.android.material.bottomsheet.BottomSheetDialog(this)
        fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
        val orange = Color.rgb(255, 165, 0)
        val panel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(8), dp(4), dp(8), dp(8))
            background = android.graphics.drawable.GradientDrawable().apply {
                setColor(Color.rgb(21, 21, 21))
                setStroke(dp(1).coerceAtLeast(1), orange)
                cornerRadius = dp(8).toFloat()
            }
        }
        val header = LinearLayout(this).apply { gravity = android.view.Gravity.CENTER_VERTICAL }
        val labels = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        labels.addView(TextView(this).apply {
            text = title; textSize = 16f; setTextColor(Color.WHITE)
            setTypeface(null, android.graphics.Typeface.BOLD)
        })
        if (subtitle.isNotEmpty()) labels.addView(TextView(this).apply {
            text = subtitle; textSize = 12f; setTextColor(Color.LTGRAY)
            typeface = android.graphics.Typeface.MONOSPACE
        })
        header.addView(labels, LinearLayout.LayoutParams(0, -2, 1f))
        header.addView(Button(this).apply {
            text = "×"; textSize = 23f; setTextColor(orange)
            contentDescription = "閉じる"
            background = null; minWidth = 0; minimumWidth = 0; minimumHeight = dp(48)
            setPadding(0, 0, 0, 0)
            setOnClickListener { dialog.dismiss() }
        }, LinearLayout.LayoutParams(dp(48), -2))
        panel.addView(header)
        actions.chunked(2).forEach { pair ->
            val row = LinearLayout(this)
            pair.forEachIndexed { index, (label, action) ->
                val button = Button(this).apply {
                    text = label; textSize = 14f; setTextColor(Color.WHITE); isAllCaps = false
                    setTypeface(null, android.graphics.Typeface.BOLD)
                    minWidth = 0; minimumWidth = 0; minimumHeight = dp(62)
                    setPadding(dp(5), dp(6), dp(5), dp(6))
                    backgroundTintList = null
                    background = android.graphics.drawable.GradientDrawable().apply {
                        setColor(Color.rgb(46, 46, 46))
                        setStroke(dp(1).coerceAtLeast(1), orange)
                        cornerRadius = dp(4).toFloat()
                    }
                    setOnClickListener { dialog.dismiss(); action() }
                }
                row.addView(button, LinearLayout.LayoutParams(0, -2, 1f).apply {
                    if (index > 0) marginStart = dp(5)
                })
                if (BuildConfig.DEBUG) button.viewTreeObserver.addOnGlobalLayoutListener {
                    val xy = IntArray(2)
                    button.getLocationOnScreen(xy)
                    val bounds = "${xy[0]},${xy[1]},${xy[0] + button.width},${xy[1] + button.height}"
                    Log.d("SailingUiBounds", "ACTION label=${label.replace("\n", "")} bounds=$bounds")
                    if (label == "ここにウェイポイントを作成") Log.d("SailingUiBounds", "MAPOPS create=$bounds")
                }
            }
            panel.addView(row, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(5) })
        }
        dialog.setContentView(android.widget.ScrollView(this).apply {
            setPadding(dp(4), 0, dp(4), dp(4))
            addView(panel)
        })
        dialog.show()
        (panel.parent?.parent as? View)?.setBackgroundColor(Color.TRANSPARENT)
        dialog.window?.clearFlags(android.view.WindowManager.LayoutParams.FLAG_DIM_BEHIND)
        dialog.behavior.state = com.google.android.material.bottomsheet.BottomSheetBehavior.STATE_EXPANDED
    }

    private fun showMapOperations(lat: Double, lon: Double) {
        val coords = NavigationUtils.formatDm(lat,true)+", "+NavigationUtils.formatDm(lon,false)
        val showWaypoints = displayPrefs.getBoolean("showWaypoints",true)
        val showCourse = displayPrefs.getBoolean("showCourse",true)
        showPhoneMapPanel("地図の操作", coords, listOf(
            "ここにウェイポイントを作成" to { createMapWaypoint(lat,lon) },
            "座標をコピー" to { (getSystemService(CLIPBOARD_SERVICE) as android.content.ClipboardManager).setPrimaryClip(android.content.ClipData.newPlainText("座標",coords)); Toast.makeText(this,"座標をコピーしました",Toast.LENGTH_SHORT).show() },
            (if (showWaypoints) "ウェイポイントを非表示" else "ウェイポイントを表示") to { displayPrefs.edit().putBoolean("showWaypoints",!showWaypoints).apply(); mapPanel?.setDisplayOptions(!showWaypoints,showCourse) },
            (if (showCourse) "進路ラインを隠す" else "進路ラインを表示") to { displayPrefs.edit().putBoolean("showCourse",!showCourse).apply(); mapPanel?.setDisplayOptions(showWaypoints,!showCourse) },
        ))
    }
    private fun showNavigationOptions() {
        showPhoneMapPanel("ナビゲーションのオプション", "", listOf(
            "新規ウェイポイント" to { pendingNavigation = false; showNewWaypointDialog(makeTarget = true) },
            "既存ウェイポイント\n（近い順）" to { showTargetList(true) },
            "既存ウェイポイント\n（最近）" to { showTargetList(false) },
            "目標なし" to { clearTarget() }
        ))
    }
    private fun showTargetList(nearest: Boolean) = showWaypointManager(nearest)
    private fun confirmTarget(waypoint: Waypoint) {
        androidx.appcompat.app.AlertDialog.Builder(this).setTitle(waypoint.name)
            .setMessage(NavigationUtils.formatDm(waypoint.lat,true)+", "+NavigationUtils.formatDm(waypoint.lon,false))
            .setNegativeButton("キャンセル",null).setPositiveButton("Go!") { _,_ ->
                activeWaypoint = waypoint; waypointStore.setActiveId(waypoint.id); renderWaypointList(); updateNavigationUi(); mapPanel?.followLocation()
            }.show().also { dialog ->
                if (BuildConfig.DEBUG) dialog.window?.decorView?.viewTreeObserver?.addOnGlobalLayoutListener {
                    val button=dialog.getButton(android.content.DialogInterface.BUTTON_POSITIVE);val xy=IntArray(2);button.getLocationOnScreen(xy)
                    android.util.Log.d("SailingUiBounds", "GO bounds=${xy[0]},${xy[1]},${xy[0]+button.width},${xy[1]+button.height}")
                }
            }
    }
    private fun showMapLibrary() {
        MapLibraryDialog(this,{waypoints.toList()},{library},{items,updated ->
            runCatching { waypointStore.saveLibrary(items,updated);waypoints.clear();waypoints.addAll(items.map{if(it.group.isBlank())it.copy(group=mainWaypointFolder)else it});library=updated
                activeWaypoint=waypoints.firstOrNull{it.id==activeWaypoint?.id};renderWaypointList();updateNavigationUi();debug("Map library saved groups=${library.groups.size} features=${library.features.size}") }.onFailure(::transferError)
        },{items,features,format -> runCatching {
            require(items.isNotEmpty() || features.isNotEmpty()) { "出力する地点・図形を選んでください" }
            pendingExport=if(format=="json")WaypointArchive.encode(items)else KmlArchive.encode(items,features,format=="kmz")
            exportWaypointsDocument.launch("SailingGPS-waypoints-${System.currentTimeMillis()}.$format")
        }.onFailure(::transferError) },{ refresh ->
            refreshMapLibraryAfterImport = refresh
            runCatching { importWaypointsDocument.launch(arrayOf("*/*")) }
                .onFailure { refreshMapLibraryAfterImport = null; transferError(it) }
        }).show()
    }

    private fun showDisplayModePicker() {
        val names = listOf("スピードメーター", "ナビゲーション", "セーリング", "タイマー", "シグナル", "風・マーク記録")
        val descriptions = listOf(
            "SOG速度を大きく表示",
            "地図・目標方位・距離",
            "SOG・COG・目標方位を大きく表示",
            "スタートまでの時間を計測",
            "旗の順序と合図音を表示",
            "風向・風速とA/Bマーク位置をCSVに記録"
        )
        showPhoneMenu(
            left = names.mapIndexed { index, name ->
                PhoneMenuItem(name, descriptions[index], index == currentDisplayMode) { setDisplayMode(index) }
            } + PhoneMenuItem("戻る", highlighted = true, action = ::showNavigationMenu),
            title = "モード選択",
            onCancel = ::showNavigationMenu
        )
    }

    private fun newWaypointDraft(lat: Double = latestLat ?: 0.0, lon: Double = latestLon ?: 0.0) = Waypoint(
        name = java.text.SimpleDateFormat("yyyy/MM/dd HH:mm", java.util.Locale.getDefault()).format(java.util.Date()),
        lat = lat, lon = lon, mark = draftMark, color = draftColor, group = mainWaypointFolder
    )

    private fun showNewWaypointDialog(makeTarget: Boolean = false) =
        showWaypointEditor(newWaypointDraft(), makeTarget = makeTarget)

    private val listAccent get() = Color.rgb(255, 159, 10)

    private fun listButton(label: String, color: Int = listAccent, action: () -> Unit) =
        Button(this).apply {
            text = label
            isAllCaps = false
            background = null
            minWidth = 0
            minimumWidth = 0
            minimumHeight = dp(48)
            setTextColor(color)
            setOnClickListener { action() }
        }

    private fun listBackground(color: Int, radius: Int = 12) = android.graphics.drawable.GradientDrawable().apply {
        setColor(color)
        cornerRadius = dp(radius).toFloat()
    }

    private fun listGroup() = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = listBackground(Color.rgb(28, 28, 30))
        clipToOutline = true
    }

    private fun showWaypointManager(nearest: Boolean = false) {
        val dialog = androidx.appcompat.app.AppCompatDialog(this)
        val list = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(6), dp(16), dp(18))
        }
        var folder = mainWaypointFolder
        fun render() {
            list.removeAllViews()
            val group = listGroup().apply { background = listBackground(Color.rgb(44, 44, 46)) }
            val folders = (waypointFolders + mainWaypointFolder).distinct()
            group.addView(listButton(if (activeWaypoint == null) "目標なし  ✓" else "目標なし") {
                clearTarget()
                dialog.dismiss()
            }.apply { gravity = android.view.Gravity.CENTER_VERTICAL or android.view.Gravity.START })
            group.addView(listButton("フォルダ　${folder}${
                if (folder == mainWaypointFolder) " ★デフォルト" else ""
            }　▾") {
                androidx.appcompat.app.AlertDialog.Builder(this)
                    .setTitle("フォルダ")
                    .setSingleChoiceItems(folders.toTypedArray(), folders.indexOf(folder)) { picker, index ->
                        folder = folders[index]
                        picker.dismiss()
                        render()
                    }.setNegativeButton("キャンセル", null).show()
            }.apply { gravity = android.view.Gravity.CENTER_VERTICAL or android.view.Gravity.START })
            group.addView(TextView(this).apply {
                text = "現在地WPの保存先：$mainWaypointFolder"
                setTextColor(listAccent)
                textSize = 13f
                setPadding(dp(16), dp(8), dp(16), dp(8))
            })
            group.addView(listButton(
                if (folder == mainWaypointFolder) "このフォルダがデフォルトです" else "このフォルダをデフォルトにする",
                if (folder == mainWaypointFolder) Color.LTGRAY else listAccent
            ) {
                displayPrefs.edit().putString("mainWaypointFolder", folder).apply()
                renderWaypointList()
                render()
            }.apply {
                isEnabled = folder != mainWaypointFolder
                gravity = android.view.Gravity.CENTER_VERTICAL or android.view.Gravity.START
            })
            list.addView(group)
            val lat = latestLat
            val lon = latestLon
            val items = waypoints.filter { it.group == folder }.let { points ->
                if (nearest && lat != null && lon != null) points.sortedBy { NavigationUtils.distanceMeters(lat, lon, it.lat, it.lon) }
                else points.asReversed()
            }
            val rows = listGroup()
            if (items.isEmpty()) rows.addView(TextView(this).apply {
                text = "このフォルダにウェイポイントはありません"
                setTextColor(Color.LTGRAY)
                setPadding(dp(16), dp(15), dp(16), dp(15))
            })
            items.forEachIndexed { i, wp ->
                val row = LinearLayout(this).apply { gravity = android.view.Gravity.CENTER_VERTICAL }
                val itemColor = runCatching { Color.parseColor(wp.color) }.getOrDefault(listAccent)
                fun askDelete() {
                    androidx.appcompat.app.AlertDialog.Builder(this).setTitle("ウェイポイントを削除")
                        .setMessage(wp.name).setNegativeButton("キャンセル", null)
                        .setPositiveButton("削除") { _, _ ->
                            runCatching { deleteWaypoint(wp) }.onSuccess { render() }.onFailure(::transferError)
                        }.show()
                }
                val entry = LinearLayout(this).apply {
                    orientation = LinearLayout.VERTICAL
                    setPadding(dp(16), dp(10), dp(4), dp(10))
                    minimumHeight = dp(54)
                    isFocusable = true
                    setOnClickListener { dialog.dismiss(); confirmTarget(wp) }
                    setOnLongClickListener { askDelete(); true }
                    addView(LinearLayout(this@MainActivity).apply {
                        gravity = android.view.Gravity.CENTER_VERTICAL
                        if (wp.mark in MarineMarks.names) {
                            val side = dp(20)
                            val icon = android.graphics.Bitmap.createBitmap(side, side, android.graphics.Bitmap.Config.ARGB_8888)
                            MarineMarks.draw(android.graphics.Canvas(icon), wp.mark, side / 2f, side / 2f, side.toFloat(), itemColor)
                            addView(android.widget.ImageView(this@MainActivity).apply { setImageBitmap(icon) },
                                LinearLayout.LayoutParams(side, side).apply { marginEnd = dp(6) })
                        }
                        addView(TextView(this@MainActivity).apply {
                            text = (if (wp.mark in MarineMarks.names) "" else "${wp.mark} ") + wp.name +
                                if (activeWaypoint?.id == wp.id) "  ✓" else ""
                            textSize = 17f
                            setTextColor(itemColor)
                        })
                    })
                    addView(TextView(this@MainActivity).apply {
                        text = "${displayCoordinate(wp.lat, true)} / ${displayCoordinate(wp.lon, false)}"
                        textSize = 12f
                        setTextColor(Color.LTGRAY)
                    })
                }
                if (BuildConfig.DEBUG) entry.doOnLayoutForPreview(wp.name)
                androidx.core.view.ViewCompat.addAccessibilityAction(entry, "削除") { _, _ -> askDelete(); true }
                row.addView(entry, LinearLayout.LayoutParams(0, -2, 1f))
                row.addView(listButton("編集") { dialog.dismiss(); editWaypoint(wp) }.apply {
                    contentDescription = "${wp.name}を編集"
                })
                rows.addView(row)
                if (i < items.lastIndex) rows.addView(View(this).apply { setBackgroundColor(Color.rgb(58, 58, 60)) },
                    LinearLayout.LayoutParams(-1, dp(1)).apply { marginStart = dp(16) })
            }
            list.addView(rows, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(16) })
        }
        render()
        showPhoneListSheet(dialog, if (nearest) "目標・近い順" else "ウェイポイント・最近", "完了", list, add = { showNewWaypointDialog() }, roundedList = true)
    }

    private fun View.doOnLayoutForPreview(label: String) {
        addOnLayoutChangeListener { view, _, _, _, _, _, _, _, _ ->
            val xy = IntArray(2)
            view.getLocationOnScreen(xy)
            android.util.Log.d("SailingUiBounds", "ACTION label=$label bounds=${xy[0]},${xy[1]},${xy[0] + view.width},${xy[1] + view.height}")
        }
    }

    private fun deleteWaypoint(wp: Waypoint) {
        val updated = library.copy(features = library.features.map { feature ->
            if (wp.id in feature.waypointIds) feature.copy(coordinates = feature.points(waypoints), waypointIds = emptyList()) else feature
        })
        val remaining = waypoints.filterNot { it.id == wp.id }
        waypointStore.saveLibrary(remaining, updated)
        library = updated
        waypoints.removeAll { it.id == wp.id }
        if (activeWaypoint?.id == wp.id) activeWaypoint = null
        waypointStore.setActiveId(activeWaypoint?.id)
        renderWaypointList()
        updateNavigationUi()
    }

    private fun showPhoneListSheet(
        dialog: androidx.appcompat.app.AppCompatDialog,
        title: String,
        closeLabel: String,
        content: View,
        add: (() -> Unit)? = null,
        rightAction: View? = null,
        roundedList: Boolean = false
    ) {
        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.BLACK)
        }
        val panel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            if (roundedList) {
                background = listBackground(Color.rgb(28, 28, 30), 22)
                clipToOutline = true
            }
        }
        fun capsule(button: Button, wide: Boolean = false): Button = button.apply {
            if (roundedList) {
                backgroundTintList = null
                background = android.graphics.drawable.RippleDrawable(
                    android.content.res.ColorStateList.valueOf(0x32FFFFFF),
                    listBackground(Color.rgb(58, 58, 60), 22),
                    null
                )
                if (wide) setPadding(dp(14), 0, dp(14), 0)
            }
        }
        val toolbar = LinearLayout(this).apply {
            gravity = android.view.Gravity.CENTER_VERTICAL
            val side = dp(if (roundedList) 16 else 4)
            setPadding(side, dp(if (roundedList) 6 else 0), side, 0)
            addView(capsule(listButton(closeLabel, if (roundedList && closeLabel == "閉じる") Color.WHITE else listAccent) {
                dialog.dismiss()
            }, wide = true))
            addView(View(this@MainActivity), LinearLayout.LayoutParams(0, dp(1), 1f))
            if (add != null) addView(capsule(listButton("+") { dialog.dismiss(); add() }).apply {
                textSize = 24f
                contentDescription = "新規ウェイポイント"
            }, LinearLayout.LayoutParams(dp(48), -2))
            if (rightAction != null) addView(rightAction)
        }
        container.isFocusableInTouchMode = true
        panel.addView(toolbar)
        val scroll = android.widget.ScrollView(this).apply {
            isFillViewport = true
            addView(LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                addView(TextView(this@MainActivity).apply {
                    text = title
                    textSize = 30f
                    setTextColor(Color.WHITE)
                    setTypeface(null, android.graphics.Typeface.BOLD)
                    setPadding(dp(16), dp(4), dp(16), dp(10))
                    androidx.core.view.ViewCompat.setAccessibilityHeading(this, true)
                })
                addView(content, LinearLayout.LayoutParams(-1, -2))
            })
        }
        panel.addView(scroll, LinearLayout.LayoutParams(-1, 0, 1f))
        container.addView(panel, LinearLayout.LayoutParams(-1, -1))
        showDarkFullScreenDialog(dialog, container)
    }

    private fun showDarkFullScreenDialog(dialog: androidx.appcompat.app.AppCompatDialog, container: View) {
        dialog.supportRequestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
        dialog.setContentView(container)
        val window = dialog.window
        window?.setBackgroundDrawable(android.graphics.drawable.ColorDrawable(Color.BLACK))
        window?.setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE or
            android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN)
        if (window != null) {
            androidx.core.view.WindowCompat.setDecorFitsSystemWindows(window, false)
            val bars = androidx.core.view.WindowCompat.getInsetsController(window, container)
            bars.isAppearanceLightStatusBars = false
            bars.isAppearanceLightNavigationBars = false
            androidx.core.view.ViewCompat.setOnApplyWindowInsetsListener(container) { view, insets ->
                val safe = insets.getInsets(androidx.core.view.WindowInsetsCompat.Type.systemBars() or
                    androidx.core.view.WindowInsetsCompat.Type.displayCutout() or androidx.core.view.WindowInsetsCompat.Type.ime())
                view.setPadding(safe.left, safe.top, safe.right, safe.bottom)
                insets
            }
        }
        dialog.show()
        container.requestFocus()
        window?.setLayout(-1, -1)
        androidx.core.view.ViewCompat.requestApplyInsets(container)
    }

    private fun resetTripCounter() {
        getSharedPreferences("tripCounter", MODE_PRIVATE).edit()
            .putString("distance", "0")
            .putString("seconds", "0")
            .apply()
        updateNavigationUi()
        Toast.makeText(this, "カウンターをリセットしました（保存した航跡は保持）", Toast.LENGTH_SHORT).show()
    }

    private fun writeLogCsv(uri: android.net.Uri?, content: String?, label: String) {
        if (uri == null || content == null) return
        runCatching {
            contentResolver.openOutputStream(uri, "wt")?.bufferedWriter(Charsets.UTF_8)?.use { it.write(content) }
                ?: error("保存先を開けません")
            Toast.makeText(this, label + "を保存しました", Toast.LENGTH_LONG).show()
        }.onFailure { Toast.makeText(this, label + "の保存に失敗しました: " + it.message, Toast.LENGTH_LONG).show() }
    }

    private fun showWindMarkLog() {
        if (isFinishing || isDestroyed || windMarkDialog?.isShowing == true) return
        try {
            createWindMarkLogDialog()
        } catch (error: RuntimeException) {
            windMarkDialog = null
            debug("Wind/mark log screen failed: ${error.javaClass.simpleName}: ${error.message}")
            Toast.makeText(this, "記録画面を開けませんでした。アプリを更新して再度お試しください", Toast.LENGTH_LONG).show()
            if (currentDisplayMode == 5) setDisplayMode(0)
        }
    }

    private fun createWindMarkLogDialog() {
        val store = WindMarkLogStore(this)
        fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
        val markTagInput = android.widget.EditText(this).apply {
            hint = "マーク名（例: 1, 2S, 2P）"
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS
            setTextColor(Color.WHITE); setHintTextColor(Color.LTGRAY)
        }
        fun currentPosition(): Pair<Double, Double>? {
            val age = (android.os.SystemClock.elapsedRealtime() - latestFixAt) / 1000.0
            val lat = latestLat; val lon = latestLon
            return if (lat != null && lon != null && latestFixAt > 0 && latestAccuracyM?.let { it >= 0 } == true && age in 0.0..60.0) lat to lon else null
        }
        fun coordinate(value: Pair<Double, Double>?): String =
            value?.let { "%.6f, %.6f".format(java.util.Locale.US, it.first, it.second) } ?: "GPS受信待ち"
        fun label(text: String, size: Float = 16f) = TextView(this).apply {
            this.text = text
            textSize = size
            setTextColor(Color.WHITE)
            setPadding(dp(12), dp(8), dp(12), dp(8))
        }
        fun action(text: String, click: () -> Unit) = androidx.appcompat.widget.AppCompatButton(this).apply {
            this.text = text
            configurePhoneButton(this, 0xff232325.toInt(), 0xffff9f0a.toInt(), 15f)
            gravity = android.view.Gravity.START or android.view.Gravity.CENTER_VERTICAL
            setOnClickListener { click() }
        }
        fun recordNotice() = label("", 13f).apply {
            setTextColor(Color.rgb(255, 159, 10))
            visibility = View.GONE
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        val markNotice = recordNotice()
        val windNotice = recordNotice()
        fun showRecordNotice(view: TextView, message: String) {
            view.text = message
            view.visibility = View.VISIBLE
        }
        fun rounded(fill: Int, radius: Int = 18) = listBackground(fill, radius)
        fun buttonColors(normal: Int) = android.content.res.ColorStateList(
            arrayOf(intArrayOf(-android.R.attr.state_enabled), intArrayOf()),
            intArrayOf(0xff66666a.toInt(), normal)
        )
        fun shareCsv(fileName: String, value: String, fallback: () -> Unit) {
            runCatching {
                val cache = java.io.File(cacheDir, "shared-csv")
                val old = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
                cache.listFiles()?.filter { it.lastModified() < old }?.forEach { it.deleteRecursively() }
                val folder = java.io.File(cache, java.util.UUID.randomUUID().toString())
                check(folder.mkdirs()) { "CSVの一時フォルダを作成できません" }
                val file = java.io.File(folder, fileName)
                file.writeText(value, Charsets.UTF_8)
                val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
                startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                    type = "text/csv"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    clipData = android.content.ClipData.newRawUri(fileName, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }, "CSVを共有"))
            }.onFailure { fallback() }
        }

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; setPadding(dp(16), dp(8), dp(16), dp(16)); setBackgroundColor(Color.BLACK)
        }
        val tabs = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            background = rounded(0xff202022.toInt(), 24)
            setPadding(dp(8), dp(2), dp(8), dp(2))
        }
        fun sectionHeader(title: String) = label(title, 13f).apply {
            setTextColor(Color.LTGRAY)
            setPadding(dp(4), dp(16), dp(4), dp(5))
        }
        fun formGroup() = listGroup().apply {
            background = rounded(0xff1c1c1e.toInt())
        }
        fun separator() = View(this).apply {
            setBackgroundColor(0xff3a3a3c.toInt())
            layoutParams = LinearLayout.LayoutParams(-1, dp(1)).apply { marginStart = dp(12) }
        }
        val markInputGroup = formGroup()
        val windInputGroup = formGroup()
        val markPanel = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val windPanel = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val locationLabel = label("")
        val windLocationLabel = label("")
        val markCount = sectionHeader("記録済み: " + store.marks().size + "件")
        val windCount = sectionHeader("記録済み: " + store.winds().size + "件")
        val directionInput = android.widget.EditText(this).apply {
            hint = "0–360"
            inputType = android.text.InputType.TYPE_CLASS_NUMBER or android.text.InputType.TYPE_NUMBER_FLAG_DECIMAL
            setTextColor(Color.WHITE); setHintTextColor(Color.LTGRAY)
        }
        val speedInput = android.widget.EditText(this).apply {
            hint = "例 8.5"
            inputType = android.text.InputType.TYPE_CLASS_NUMBER or android.text.InputType.TYPE_NUMBER_FLAG_DECIMAL
            setTextColor(Color.WHITE); setHintTextColor(Color.LTGRAY)
        }
        fun fieldRow(title: String, field: android.widget.EditText, unit: String) =
            LinearLayout(this).apply {
                gravity = android.view.Gravity.CENTER_VERTICAL
                addView(label(title), LinearLayout.LayoutParams(0, -2, 1f))
                field.gravity = android.view.Gravity.END or android.view.Gravity.CENTER_VERTICAL
                field.contentDescription = title
                addView(field, LinearLayout.LayoutParams(dp(84), -2))
                addView(label(unit))
            }
        lateinit var recordMark: Button
        lateinit var recordWind: Button
        lateinit var clearLogs: Button
        lateinit var chooseLogDay: Button
        lateinit var deleteLogDay: Button
        var logDay: String? = null
        val dayCounts = label("", 14f)
        val undated = label("日付不明の記録は日付別削除の対象外です。", 13f)
        fun renderCounts() {
            val marks = store.marks().size
            val winds = store.winds().size
            markCount.text = "記録済み: ${marks}件"
            windCount.text = "記録済み: ${winds}件"
            clearLogs.isEnabled = marks != 0 || winds != 0
            val days = store.availableDays()
            if (logDay?.let { it in days } != true) logDay = null
            chooseLogDay.isEnabled = days.isNotEmpty()
            chooseLogDay.text = logDay ?: "日付を選択"
            deleteLogDay.isEnabled = logDay != null
            val counts = logDay?.let(store::dayCounts)
            dayCounts.visibility = if (counts == null) View.GONE else View.VISIBLE
            dayCounts.text = counts?.let { "マーク ${it.first}件・風 ${it.second}件" } ?: ""
            undated.visibility = if (store.hasUndatedRows()) View.VISIBLE else View.GONE
        }
        fun renderLocation() {
            val point = currentPosition()
            val value = coordinate(point)
            locationLabel.text = "現在地: $value"
            windLocationLabel.text = "記録位置: $value"
            val color = if (point == null) Color.rgb(255, 159, 10) else Color.LTGRAY
            locationLabel.setTextColor(color)
            windLocationLabel.setTextColor(color)
            recordMark.isEnabled = point != null && markTagInput.text.toString().isNotBlank()
            recordWind.isEnabled = point != null
        }
        val markTab = action("マーク") {}
        val windTab = action("風") {}
        fun selectTab(showWind: Boolean) {
            markPanel.visibility = if (showWind) View.GONE else View.VISIBLE
            windPanel.visibility = if (showWind) View.VISIBLE else View.GONE
            listOf(markTab, windTab).forEachIndexed { index, button ->
                val selected = (index == 1) == showWind
                button.isSelected = selected
                button.backgroundTintList = null
                button.background = if (selected) android.graphics.drawable.InsetDrawable(
                    rounded(0xff68686c.toInt(), 20), 0, dp(6), 0, dp(6)
                ) else null
                button.gravity = android.view.Gravity.CENTER
                button.setTextColor(Color.WHITE)
            }
            renderLocation()
        }
        markTab.setOnClickListener { selectTab(false) }
        windTab.setOnClickListener { selectTab(true) }
        tabs.addView(markTab, LinearLayout.LayoutParams(0, -2, 1f))
        tabs.addView(windTab, LinearLayout.LayoutParams(0, -2, 1f))

        markPanel.addView(sectionHeader("マーク位置"))
        markInputGroup.addView(locationLabel)
        markInputGroup.addView(separator())
        markInputGroup.addView(markTagInput.apply {
            setSingleLine(true)
            background = null
            minimumHeight = dp(45)
            setPadding(dp(12), 0, dp(12), 0)
        })
        recordMark = action("現在地のマークを記録") {
            val point = currentPosition()
            val tag = markTagInput.text.toString().trim()
            if (point == null) showRecordNotice(markNotice, "GPS位置を取得できません")
            else if (tag.isEmpty()) showRecordNotice(markNotice, "マーク名を入力してください")
            else {
                val (date, time) = WindMarkLogStore.markDateTime()
                runCatching { store.add(MarkLogRow(date, time, tag, point.first, point.second)) }
                    .onSuccess {
                        markTagInput.text.clear()
                        renderCounts()
                        showRecordNotice(markNotice, "マーク位置を保存しました")
                    }.onFailure(::transferError)
            }
        }
        markInputGroup.addView(separator())
        markInputGroup.addView(recordMark.apply {
            background = null
            setTextColor(buttonColors(0xff409cff.toInt()))
        })
        markPanel.addView(markInputGroup)
        markPanel.addView(markNotice)
        markPanel.addView(markCount)
        val shareMarks = action("マークCSVを共有") {
            val csv = store.markCsv()
            shareCsv("mark-log.csv", csv) {
                pendingMarkCsvText = csv
                exportMarkCsvDocument.launch("mark-log.csv")
            }
        }
        markPanel.addView(shareMarks.apply {
            backgroundTintList = null
            background = android.graphics.drawable.RippleDrawable(
                android.content.res.ColorStateList.valueOf(0x26FFFFFF),
                rounded(0xff1c1c1e.toInt(), 24), null
            )
        })

        windPanel.addView(sectionHeader("風の記録"))
        windInputGroup.addView(windLocationLabel)
        windInputGroup.addView(separator())
        windInputGroup.addView(fieldRow("風向（風上の方位）", directionInput.apply { background = null }, "°"))
        windInputGroup.addView(separator())
        windInputGroup.addView(fieldRow("風速", speedInput.apply { background = null }, "kn"))
        recordWind = action("現在地で風を記録") {
            val point = currentPosition()
            val direction = directionInput.text.toString().toDoubleOrNull()
            val speed = speedInput.text.toString().toDoubleOrNull()
            if (point == null) showRecordNotice(windNotice, "GPS位置を取得できません")
            else if (direction == null || direction !in 0.0..360.0 || speed == null || !speed.isFinite() || speed < 0.0)
                showRecordNotice(windNotice, "風向は0〜360°、風速は0以上の数値を入力してください")
            else {
                val (date, time) = WindMarkLogStore.markDateTime()
                runCatching { store.add(WindLogRow(time, point.first, point.second,
                    if (direction == 360.0) 0.0 else direction, speed, date)) }
                    .onSuccess {
                        renderCounts()
                        renderLocation()
                        showRecordNotice(windNotice, "風を保存しました")
                    }.onFailure(::transferError)
            }
        }
        windInputGroup.addView(separator())
        windInputGroup.addView(recordWind.apply {
            background = null
            setTextColor(buttonColors(0xff409cff.toInt()))
        })
        windPanel.addView(windInputGroup)
        windPanel.addView(windNotice)
        windPanel.addView(windCount)
        val shareWind = action("風CSVを共有") {
            val csv = store.windCsv()
            shareCsv("wind-log.csv", csv) {
                pendingWindCsvText = csv
                exportWindCsvDocument.launch("wind-log.csv")
            }
        }
        windPanel.addView(shareWind.apply {
            backgroundTintList = null
            background = android.graphics.drawable.RippleDrawable(
                android.content.res.ColorStateList.valueOf(0x26FFFFFF),
                rounded(0xff1c1c1e.toInt(), 24), null
            )
        })
        if (BuildConfig.DEBUG) listOf(
            markTagInput to "mark-tag", recordMark to "record-mark", shareMarks to "share-marks",
            directionInput to "wind-direction", speedInput to "wind-speed", recordWind to "record-wind",
            shareWind to "share-wind"
        ).forEach { (control, id) -> control.doOnLayoutForPreview(id) }

        markTagInput.addTextChangedListener(object : android.text.TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = renderLocation()
            override fun afterTextChanged(s: android.text.Editable?) = Unit
        })
        root.addView(tabs)
        root.addView(markPanel)
        root.addView(windPanel.apply { visibility = View.GONE })
        root.addView(sectionHeader("日付別の記録"))
        chooseLogDay = action("日付を選択") {
            val days = store.availableDays()
            androidx.appcompat.app.AlertDialog.Builder(this)
                .setTitle("日付を選択")
                .setItems(days.toTypedArray()) { _, index ->
                    logDay = days[index]
                    renderCounts()
                }
                .setNegativeButton("キャンセル", null)
                .show()
        }
        deleteLogDay = action("選んだ日を削除") {
            logDay?.let { day ->
                androidx.appcompat.app.AlertDialog.Builder(this)
                    .setTitle("選んだ日の記録を削除しますか？")
                    .setMessage("$day の風とマークだけを削除します。他の日・日付不明の記録・GPS航跡は残ります。")
                    .setNegativeButton("キャンセル", null)
                    .setPositiveButton("削除") { _, _ ->
                        val result = runCatching { store.deleteDay(day) }
                        renderCounts()
                        result.onSuccess { Toast.makeText(this, "$day の記録を削除しました", Toast.LENGTH_SHORT).show() }
                            .onFailure(::transferError)
                    }.show()
            }
        }.apply { setTextColor(buttonColors(0xffff6961.toInt())) }
        val dateGroup = formGroup()
        dateGroup.addView(chooseLogDay.apply {
            background = null
            setTextColor(buttonColors(listAccent))
        })
        dateGroup.addView(dayCounts)
        dateGroup.addView(undated)
        dateGroup.addView(separator())
        dateGroup.addView(deleteLogDay.apply { background = null })
        dateGroup.addView(separator())
        clearLogs = action("全削除") {
            androidx.appcompat.app.AlertDialog.Builder(this)
                .setTitle("風・マークの記録を全削除しますか？")
                .setMessage("風とマークの記録をすべて削除します。保存済みのGPS航跡は残ります。")
                .setNegativeButton("キャンセル", null)
                .setPositiveButton("全削除") { _, _ ->
                    runCatching { store.clearAll() }
                        .onSuccess {
                            renderCounts()
                            Toast.makeText(this, "風・マークの記録を全削除しました", Toast.LENGTH_SHORT).show()
                        }
                        .onFailure(::transferError)
                }.show()
        }.apply {
            background = null
            setTextColor(buttonColors(0xffff6961.toInt()))
        }
        dateGroup.addView(clearLogs)
        root.addView(dateGroup)
        renderCounts()
        val scroll = android.widget.ScrollView(this).apply { addView(root) }
        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.BLACK)
            isFocusableInTouchMode = true
        }
        val dialog = androidx.appcompat.app.AppCompatDialog(this)
        val toolbar = LinearLayout(this).apply {
            gravity = android.view.Gravity.CENTER_VERTICAL
            setPadding(dp(14), 0, dp(10), 0)
            setBackgroundColor(0xff121212.toInt())
        }
        toolbar.addView(View(this), LinearLayout.LayoutParams(dp(64), dp(1)))
        toolbar.addView(label("風・マーク記録", 17f).apply {
            setTypeface(null, android.graphics.Typeface.BOLD)
            gravity = android.view.Gravity.CENTER
        }, LinearLayout.LayoutParams(0, -2, 1f))
        toolbar.addView(listButton("完了") { dialog.dismiss() }, LinearLayout.LayoutParams(dp(64), -2))
        container.addView(toolbar)
        container.addView(scroll, LinearLayout.LayoutParams(-1, 0, 1f))
        dialog.setOnDismissListener {
            if(windMarkDialog === dialog) {
                windMarkDialog=null
                updateWindLogLocation=null
            }
            if (currentDisplayMode == 5) setDisplayMode(0)
        }
        windMarkDialog=dialog
        showDarkFullScreenDialog(dialog, container)
        updateWindLogLocation = ::renderLocation
        selectTab(BuildConfig.DEBUG && intent.getBooleanExtra("previewWindTab", false))
    }

    private fun showNavigationMenu() {
        if (isFinishing || isDestroyed) return
        val left = listOf(
            PhoneMenuItem("新規追跡", "新しいカウンターで記録") {
                startGpsLogging(newTrack = true)
            },
            PhoneMenuItem(if (running) "カウンターを一時停止" else "カウンターを再開") {
                if (running) pauseGpsLogging() else startGpsLogging()
            },
            PhoneMenuItem("カウンターをリセット", "保存した航跡は保持") { resetTripCounter() },
            PhoneMenuItem("地点・グループ・エリア", "入出力・円・囲み・直線") { showMapLibrary() },
            PhoneMenuItem("WPインポート", "既存の地点を残して追加") { importWaypointsDocument.launch(arrayOf("*/*")) },
            PhoneMenuItem("追跡・GPX出力") { exportGpx() },
            PhoneMenuItem("航跡一覧", "保存済み記録を確認") { showTrackList() },
            PhoneMenuItem("設定") { showSettings() },
            PhoneMenuItem("モード", "現在のモード・一覧から選択") { showDisplayModePicker() }
        )
        val right = listOf(
            PhoneMenuItem("新規ウェイポイント") { showNewWaypointDialog() },
            PhoneMenuItem("目標", activeWaypoint?.name ?: "未設定") { showNavigationOptions() },
            PhoneMenuItem("📍 ウェイポイント", "一覧・編集・削除") { showWaypointManager() },
            PhoneMenuItem("現在地に打つ", "保存先：${mainWaypointFolder}") { addCurrentLocationWaypoint() },
            PhoneMenuItem("完了", highlighted = true) {}
        )
        showPhoneMenu(left, right)
    }

    private data class PhoneMenuItem(
        val title: String,
        val detail: String = "",
        val highlighted: Boolean = false,
        val action: () -> Unit
    )

    private fun showPhoneMenu(
        left: List<PhoneMenuItem>,
        right: List<PhoneMenuItem> = emptyList(),
        title: String? = null,
        onCancel: (() -> Unit)? = null
    ) {
        if (isFinishing || isDestroyed) return
        val dialog = android.app.Dialog(this)
        dialog.requestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
        if (onCancel != null) dialog.setOnCancelListener { onCancel() }
        fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()

        fun menuColumn(items: List<PhoneMenuItem>): android.widget.ScrollView {
            val column = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
            items.forEachIndexed { index, item ->
                val label = android.text.SpannableString(
                    if (item.detail.isEmpty()) item.title else "${item.title}\n${item.detail}"
                ).apply {
                    val flags = android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE
                    setSpan(android.text.style.StyleSpan(android.graphics.Typeface.BOLD), 0, item.title.length, flags)
                    if (item.detail.isNotEmpty()) {
                        val start = item.title.length + 1
                        setSpan(android.text.style.RelativeSizeSpan(0.8f), start, length, flags)
                        setSpan(android.text.style.ForegroundColorSpan(Color.LTGRAY), start, length, flags)
                    }
                }
                val border = if (item.highlighted) Color.rgb(77, 210, 105) else Color.rgb(255, 165, 0)
                val tile = Button(this).apply {
                    text = label
                    isSelected = item.highlighted
                    textSize = 16f
                    setTextColor(Color.WHITE)
                    isAllCaps = false
                    minHeight = dp(54)
                    minimumHeight = dp(54)
                    minWidth = 0
                    minimumWidth = 0
                    gravity = android.view.Gravity.CENTER
                    setPadding(dp(5), dp(5), dp(5), dp(5))
                    val shape = android.graphics.drawable.GradientDrawable().apply {
                        setColor(Color.BLACK)
                        setStroke(dp(1).coerceAtLeast(1), border)
                        cornerRadius = dp(5).toFloat()
                    }
                    backgroundTintList = null
                    background = android.graphics.drawable.RippleDrawable(
                        android.content.res.ColorStateList.valueOf(0x44FFFFFF), shape, null
                    )
                    setOnClickListener {
                        dialog.dismiss()
                        item.action()
                    }
                }
                if (BuildConfig.DEBUG) tile.viewTreeObserver.addOnGlobalLayoutListener {
                    val xy = IntArray(2)
                    tile.getLocationOnScreen(xy)
                    Log.d("SailingUiBounds", "ACTION label=${item.title} bounds=${xy[0]},${xy[1]},${xy[0] + tile.width},${xy[1] + tile.height}")
                }
                column.addView(tile, LinearLayout.LayoutParams(-1, -2, 1f).apply {
                    if (index > 0) topMargin = dp(5)
                })
            }
            return android.widget.ScrollView(this).apply {
                isFillViewport = true
                addView(column, android.widget.FrameLayout.LayoutParams(-1, -2))
            }
        }

        val menu = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(4), dp(4), dp(4), dp(4))
            // Like the iPhone menu, do not show instrument labels or map tiles through the grid.
            setBackgroundColor(Color.BLACK)
            if (title != null) addView(LinearLayout(this@MainActivity).apply {
                gravity = android.view.Gravity.CENTER_VERTICAL
                addView(TextView(this@MainActivity).apply {
                    text = title
                    textSize = 22f
                    setTextColor(Color.WHITE)
                    setTypeface(null, android.graphics.Typeface.BOLD)
                    setPadding(dp(8), 0, 0, 0)
                }, LinearLayout.LayoutParams(0, -2, 1f))
                addView(Button(this@MainActivity).apply {
                    text = "キャンセル"
                    isAllCaps = false
                    setTextColor(Color.rgb(255, 165, 0))
                    background = null
                    minimumHeight = dp(48)
                    setOnClickListener { dialog.cancel() }
                }, LinearLayout.LayoutParams(-2, -2))
            }, LinearLayout.LayoutParams(-1, -2))
            addView(LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                addView(menuColumn(left), LinearLayout.LayoutParams(0, -1, 1f))
                if (right.isNotEmpty()) {
                    addView(View(this@MainActivity).apply { importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO },
                        LinearLayout.LayoutParams(0, -1, 0.27f))
                    addView(menuColumn(right), LinearLayout.LayoutParams(0, -1, 1f))
                }
            }, LinearLayout.LayoutParams(-1, 0, 1f))
        }
        androidx.core.view.ViewCompat.setOnApplyWindowInsetsListener(menu) { view, insets ->
            val safe = insets.getInsets(androidx.core.view.WindowInsetsCompat.Type.systemBars() or
                androidx.core.view.WindowInsetsCompat.Type.displayCutout())
            view.setPadding(safe.left + dp(4), safe.top + dp(4), safe.right + dp(4), safe.bottom + dp(4))
            insets
        }
        dialog.setContentView(menu)
        dialog.setCanceledOnTouchOutside(false)
        dialog.window?.apply {
            setBackgroundDrawable(android.graphics.drawable.ColorDrawable(Color.TRANSPARENT))
            clearFlags(android.view.WindowManager.LayoutParams.FLAG_DIM_BEHIND)
        }
        dialog.show()
        dialog.window?.setLayout(-1, -1)
        androidx.core.view.ViewCompat.requestApplyInsets(menu)
    }

    private fun showTrackList() {
        val files = GpsLoggingService.allTrackFiles(this).reversed()
        val dialog = androidx.appcompat.app.AppCompatDialog(this)
        fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
        val active = GpsLoggingService.activeSessionFile(this).takeIf { it.exists() }?.readText()?.trim()
        val list = android.widget.LinearLayout(this).apply { orientation = android.widget.LinearLayout.VERTICAL; setPadding(dp(16), dp(6), dp(16), dp(18)) }
        if (files.isEmpty()) list.addView(TextView(this).apply {
            text = "保存済みの航跡はありません"
            setTextColor(Color.LTGRAY)
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = listBackground(Color.rgb(44, 44, 46), 16)
        }, LinearLayout.LayoutParams(-1, -2))
        files.forEach { file ->
            val rows = runCatching { file.readLines().mapNotNull { line ->
                val p=line.split(','); if(p.size<8) null else {
                    val t=p[0].toLongOrNull();val lat=p[1].toDoubleOrNull();val lon=p[2].toDoubleOrNull();val speed=p[6].toDoubleOrNull()
                    if(t==null||lat==null||lon==null) null else listOf(t.toDouble(),lat,lon,speed ?: Double.NaN)
                }
            } }.getOrDefault(emptyList())
            val first=rows.firstOrNull();val last=rows.lastOrNull();var meters=0.0
            rows.zipWithNext().forEach { (a,bp) -> meters+=NavigationUtils.distanceMeters(a[1],a[2],bp[1],bp[2]) }
            val duration=if(first!=null&&last!=null) ((last[0]-first[0])/1000).toLong().coerceAtLeast(0) else 0L
            val speeds=rows.map{it[3]}.filter{it.isFinite()&&it>=0}.map{it*NavigationUtils.MPS_TO_KT}
            val date=first?.let{java.text.SimpleDateFormat("yyyy/MM/dd HH:mm",java.util.Locale.getDefault()).format(java.util.Date(it[0].toLong()))} ?: file.nameWithoutExtension
            val isRecording=active==file.name
            val card=android.widget.LinearLayout(this).apply { orientation=android.widget.LinearLayout.VERTICAL;setPadding(dp(12),dp(10),dp(12),dp(10));background=listBackground(Color.rgb(44,44,46)) }
            val info=android.widget.LinearLayout(this).apply { orientation=android.widget.LinearLayout.VERTICAL;setPadding(dp(8),0,0,0) }
            info.addView(TextView(this).apply { text=if(isRecording) "● 記録中" else date;setTextColor(if(isRecording) Color.GREEN else Color.WHITE);textSize=17f })
            info.addView(TextView(this).apply { text="${"%.2f".format(meters/1852.0)} nm   ${"%02d:%02d:%02d".format(duration/3600, (duration/60)%60, duration%60)}   ${rows.size} 点\n平均 ${if(duration>0) "%.1f".format(meters/duration*NavigationUtils.MPS_TO_KT) else "--"} kt   MAX ${speeds.maxOrNull()?.let{"%.1f".format(it)} ?: "--"} kt";setTextColor(Color.LTGRAY);textSize=14f })
            val summary=android.widget.LinearLayout(this).apply { orientation=android.widget.LinearLayout.HORIZONTAL }
            val coords=rows.map{it[1] to it[2]}
            val thumbnail=object:android.view.View(this){
                private val paint=android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply{color=Color.rgb(238,35,150);strokeWidth=4f;style=android.graphics.Paint.Style.STROKE;strokeCap=android.graphics.Paint.Cap.ROUND;strokeJoin=android.graphics.Paint.Join.ROUND}
                override fun onDraw(canvas:android.graphics.Canvas){super.onDraw(canvas);canvas.drawColor(Color.rgb(10,75,95));if(coords.size<2)return
                    val minX=coords.minOf{it.second};val maxX=coords.maxOf{it.second};val minY=coords.minOf{it.first};val maxY=coords.maxOf{it.first};val dx=(maxX-minX).coerceAtLeast(1e-6);val dy=(maxY-minY).coerceAtLeast(1e-6);val scale=minOf((width-12)/dx,(height-12)/dy);val ox=((width-dx*scale)/2).toFloat();val oy=((height-dy*scale)/2).toFloat();val path=android.graphics.Path()
                    coords.forEachIndexed{i,p->val x=ox+((p.second-minX)*scale).toFloat();val y=height-oy-((p.first-minY)*scale).toFloat();if(i==0)path.moveTo(x,y)else path.lineTo(x,y)};canvas.drawPath(path,paint)
                }
            }
            thumbnail.background = android.graphics.drawable.GradientDrawable().apply {
                setColor(Color.rgb(10, 75, 95))
                cornerRadius = dp(5).toFloat()
            }
            thumbnail.clipToOutline = true
            summary.addView(thumbnail, android.widget.LinearLayout.LayoutParams(dp(76), dp(82)))
            summary.addView(info,android.widget.LinearLayout.LayoutParams(0,-2,1f));card.addView(summary)
            val actions = android.widget.LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
            fun trackButton(label: String, destructive: Boolean = false, action: () -> Unit) =
                listButton(label, if (destructive) Color.rgb(255, 105, 97) else Color.WHITE, action).apply {
                    background = listBackground(Color.rgb(44, 44, 46), 7)
                    layoutParams = LinearLayout.LayoutParams(-2, dp(44)).apply { marginEnd = dp(4) }
                    setPadding(dp(7), 0, dp(7), 0)
                }
            actions.addView(trackButton("地図") {
                dialog.dismiss()
                setDisplayMode(1)
                mapPanel?.showTrackFile(file)
            })
            actions.addView(trackButton("GPX") {
                dialog.dismiss()
                exportGpx(file)
            })
            if (!isRecording) actions.addView(trackButton("削除", destructive = true) {
                androidx.appcompat.app.AlertDialog.Builder(this)
                    .setTitle("航跡を削除").setMessage("$date の航跡を削除しますか？")
                    .setNegativeButton("キャンセル", null)
                    .setPositiveButton("削除") { _, _ ->
                        val current = GpsLoggingService.activeSessionFile(this).takeIf { it.exists() }
                        if (current?.let { runCatching { it.readText().trim() }.getOrNull() } == file.name || !file.delete()) {
                            Toast.makeText(this, "航跡を削除できませんでした", Toast.LENGTH_SHORT).show()
                        } else {
                            dialog.dismiss()
                            showTrackList()
                        }
                    }.show()
            })
            info.addView(actions)
            list.addView(card, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(8) })
        }
        showPhoneListSheet(dialog, "航跡一覧（${files.size}件）", "閉じる", list, roundedList = true)
    }

    private fun createMapWaypoint(lat: Double, lon: Double) =
        showWaypointEditor(newWaypointDraft(lat, lon), fromMap = true)

    private fun saveCurrentLocationWaypoint(lat: Double, lon: Double) {
        val name = b.etWpName.text.toString().trim().ifEmpty { "現在地 ${waypoints.size + 1}" }
        val wp = Waypoint(name = name, lat = lat, lon = lon, mark = draftMark, color = draftColor, group = mainWaypointFolder)
        waypoints += wp
        activeWaypoint = wp
        waypointStore.saveAll(waypoints)
        waypointStore.setActiveId(wp.id)
        clearWaypointInputs()
        renderWaypointList()
        updateNavigationUi()
        mapPanel?.showWaypoints()
        Toast.makeText(this, "$name を「${wp.group}」に保存しました", Toast.LENGTH_SHORT).show()
        debug("Current location saved as WP $name")
    }

    private fun clearWaypointInputs() {
        b.etWpName.text?.clear()
        b.etLatDeg.text?.clear()
        b.etLatMin.text?.clear()
        b.etLonDeg.text?.clear()
        b.etLonMin.text?.clear()
        b.spLatDir.setSelection(0)
        b.spLonDir.setSelection(0)
    }

    private fun clearTarget() {
        activeWaypoint = null; waypointStore.setActiveId(null)
        renderWaypointList(); updateNavigationUi(); debug("Target cleared")
    }

    private fun editWaypoint(original: Waypoint) = showWaypointEditor(original, editing = true)

    private fun showWaypointEditor(draft: Waypoint, editing: Boolean = false, makeTarget: Boolean = false, fromMap: Boolean = false) {
        var mark = draft.mark
        var color = draft.color
        var folder = draft.group.ifBlank { mainWaypointFolder }
        val folders = (waypointFolders + listOf(folder, mainWaypointFolder)).distinct().sorted()
        val dialog = androidx.appcompat.app.AppCompatDialog(this)
        fun field(label: String, value: String) = android.widget.EditText(this).apply {
            hint = label
            contentDescription = label
            setSingleLine(true)
            setText(value)
            setTextColor(Color.WHITE)
            setHintTextColor(Color.LTGRAY)
            textSize = 16f
            background = null
            minimumHeight = dp(46)
            setPadding(dp(8), 0, dp(8), 0)
        }
        val name = field("名前", draft.name).apply {
            setSingleLine(false)
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE
            imeOptions = android.view.inputmethod.EditorInfo.IME_ACTION_NONE or android.view.inputmethod.EditorInfo.IME_FLAG_NO_ENTER_ACTION
            setHorizontallyScrolling(false)
            minLines = 1
            maxLines = 6
            gravity = android.view.Gravity.CENTER_VERTICAL
            setText(draft.name)
        }
        val note = field("注記", draft.note.orEmpty())
        val freeMark = field("絵文字・文字も入力できます", if (mark in MarineMarks.names) "" else mark)
        freeMark.setSingleLine(true)
        val coordinates = WaypointCoordinatePicker(this, draft.lat, draft.lon)
        val form = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            isFocusableInTouchMode = true
        }
        fun row(label: String, value: View) {
            val line = LinearLayout(this).apply { gravity = android.view.Gravity.CENTER_VERTICAL; setBackgroundColor(Color.rgb(71, 71, 71)) }
            line.addView(TextView(this).apply {
                text = label
                textSize = 14f
                setTypeface(null, android.graphics.Typeface.BOLD)
                setTextColor(listAccent)
                setBackgroundColor(Color.rgb(46, 46, 46))
                gravity = android.view.Gravity.CENTER_VERTICAL
                setPadding(dp(8), 0, dp(4), 0)
                minimumHeight = dp(46)
            }, LinearLayout.LayoutParams(dp(96), -1))
            line.addView(value, LinearLayout.LayoutParams(0, -2, 1f))
            form.addView(line, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(1) })
        }
        fun folderTitle() = folder + if (folder == mainWaypointFolder) " ★デフォルト" else ""
        val folderButton = listButton(folderTitle()) {}
        folderButton.setOnClickListener {
            androidx.appcompat.app.AlertDialog.Builder(this).setTitle("保存フォルダ")
                .setSingleChoiceItems(folders.toTypedArray(), folders.indexOf(folder)) { picker, position ->
                    folder = folders[position]
                    folderButton.text = folderTitle()
                    picker.dismiss()
                }.setNegativeButton("キャンセル", null).show()
        }
        val preview = TextView(this).apply { textSize = 16f; setPadding(dp(8), dp(12), dp(8), dp(12)) }
        val choices = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val markButtons = mutableListOf<Pair<String, Button>>()
        fun refreshMark(updateTiles: Boolean = true) {
            val selectedColor = runCatching { Color.parseColor(color) }.getOrDefault(listAccent)
            val previewName = name.text.toString().ifBlank { "ウェイポイント" }
            preview.text = if (mark in MarineMarks.names) previewName else "$mark  $previewName"
            preview.setTextColor(selectedColor)
            fun markIcon(button: TextView, symbol: String, size: Int, onTop: Boolean) {
                val side = dp(size)
                val image = android.graphics.Bitmap.createBitmap(side, side, android.graphics.Bitmap.Config.ARGB_8888)
                MarineMarks.draw(android.graphics.Canvas(image), symbol, side / 2f, side / 2f, side.toFloat(), selectedColor)
                val icon = android.graphics.drawable.BitmapDrawable(resources, image)
                button.setCompoundDrawablesWithIntrinsicBounds(if (onTop) null else icon, if (onTop) icon else null, null, null)
            }
            if (mark in MarineMarks.names) markIcon(preview, mark, 24, false)
            else preview.setCompoundDrawablesWithIntrinsicBounds(null, null, null, null)
            if (updateTiles) markButtons.forEach { (symbol, button) ->
                button.background = if (symbol == mark) listBackground(Color.rgb(93, 93, 95), 5) else null
                button.isSelected = symbol == mark
                button.setTextColor(selectedColor)
                markIcon(button, symbol, 22, true)
            }
        }
        var settingMark = false
        MarineMarks.names.chunked(4).forEach { symbols ->
            val tiles = LinearLayout(this)
            symbols.forEach { symbol ->
                val button = listButton(symbol) {
                    settingMark = true
                    freeMark.setText("")
                    settingMark = false
                    mark = symbol
                    refreshMark()
                }.apply { textSize = 10f; setPadding(dp(2), dp(4), dp(2), dp(2)) }
                markButtons += symbol to button
                tiles.addView(button, LinearLayout.LayoutParams(0, -2, 1f))
            }
            repeat(4 - symbols.size) { tiles.addView(View(this), LinearLayout.LayoutParams(0, dp(1), 1f)) }
            choices.addView(tiles)
        }
        choices.addView(freeMark)
        fun watch(input: android.widget.EditText, change: () -> Unit) {
            input.addTextChangedListener(object : android.text.TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
                override fun afterTextChanged(s: android.text.Editable?) { change() }
            })
        }
        watch(freeMark) {
            if (!settingMark) {
                mark = freeMark.text.toString().takeIf { it.isNotBlank() } ?: draft.mark
                refreshMark()
            }
        }
        watch(name) { refreshMark(updateTiles = false) }
        fun save(navigate: Boolean) {
            val edited = draft.copy(
                name = name.text.toString().trim().ifEmpty { "ウェイポイント" },
                note = note.text.toString().takeIf { it.isNotBlank() },
                lat = coordinates.latitude,
                lon = coordinates.longitude,
                mark = mark,
                color = color,
                group = folder
            )
            val updated = if (editing) waypoints.map { if (it.id == draft.id) edited else it } else waypoints + edited
            runCatching { WaypointArchive.validate(edited); waypointStore.saveAll(updated, synchronous = true) }
                .onSuccess {
                    waypoints.clear()
                    waypoints.addAll(updated)
                    if (activeWaypoint?.id == edited.id) activeWaypoint = edited
                    renderWaypointList()
                    updateNavigationUi()
                    if (editing) debug("WP edited ${edited.id}")
                    dialog.dismiss()
                    if (navigate || makeTarget) confirmTarget(edited)
                }.onFailure(::transferError)
        }
        row("名前", name)
        row("注記", note)
        row("保存フォルダ", folderButton)
        form.addView(coordinates)
        row("マーク", choices)
        row("カラー", listButton("自由に選ぶ") {
            WaypointAppearanceDialog.show(this, mark, color, colorOnly = true) { _, picked ->
                color = picked
                refreshMark()
            }
        })
        row("プレビュー", preview)
        row("マップ", TextView(this).apply {
            text = "保存後、地図に表示します"
            setTextColor(Color.LTGRAY)
            setPadding(dp(8), dp(12), dp(8), dp(12))
        })
        row("操作", listButton("保存してナビゲート", Color.BLACK) { save(true) }.apply {
            background = listBackground(listAccent, 6)
        })
        refreshMark()
        val done = listButton("完了") { save(false) }
        showPhoneListSheet(dialog, "ウェイポイント", "キャンセル", form, rightAction = done)
        if (BuildConfig.DEBUG && (editing || fromMap)) {
            val decor = dialog.window?.decorView
            val boundsLogger = object : Runnable {
                private var attempts = 0
                override fun run() {
                    if (!dialog.isShowing || attempts++ >= 24) return
                    fun bounds(view: View): String {
                        val xy = IntArray(2)
                        view.getLocationOnScreen(xy)
                        return "${xy[0]},${xy[1]},${xy[0] + view.width},${xy[1] + view.height}"
                    }
                    android.util.Log.d("SailingUiBounds", "${if (fromMap) "DIALOG" else "EDIT"} input=${bounds(name)} save=${bounds(done)}")
                    decor?.postDelayed(this, 250)
                }
            }
            decor?.post(boundsLogger)
            if (editing && intent.getBooleanExtra("autoSaveWaypointEdit", false)) decor?.postDelayed({
                intent.getStringExtra("editWaypointName")?.let(name::setText)
                done.performClick()
            }, 750)
        }
    }

    private var waypointFolder = ""
    private val waypointFolders: List<String> get() = (library.groups+waypoints.map{it.group}).filter{it.isNotBlank()}.distinct().sorted()
    private val mainWaypointFolder: String get() = DefaultWaypointFolder.resolve(displayPrefs.getString("mainWaypointFolder",null),library.groups,waypoints.map{it.group})
    private fun renderWaypointList() {
        mapPanel?.setWaypoints(waypoints, activeWaypoint, library.hiddenGroups)
        mapPanel?.setFeatures(library.features.filter { it.visible && it.group !in library.hiddenGroups },waypoints)
        if(waypointFolder !in waypointFolders)waypointFolder=mainWaypointFolder
        b.waypointContainer.removeAllViews()
        b.waypointContainer.addView(Button(this).apply {
            text = if (activeWaypoint == null) "目標なし（選択中）" else "目標なし"
            setOnClickListener { clearTarget() }
        })
        b.waypointContainer.addView(TextView(this).apply { text="現在地WPの保存先：$mainWaypointFolder";setTextColor(Color.rgb(255,170,0)) })
        val folders=waypointFolders
        b.waypointContainer.addView(Button(this).apply {
            text="フォルダ: ${waypointFolder.ifEmpty{"メインフォルダ"}} ▾"
            setOnClickListener { androidx.appcompat.app.AlertDialog.Builder(this@MainActivity).setTitle("フォルダ").setItems(folders.map{it + if(it==mainWaypointFolder)" ★デフォルト" else ""}.toTypedArray()){_,i->waypointFolder=folders[i];renderWaypointList()}.show() }
        })
        b.waypointContainer.addView(Button(this).apply { text=if(waypointFolder==mainWaypointFolder)"このフォルダがデフォルトです" else "このフォルダをデフォルトにする";isEnabled=waypointFolder!=mainWaypointFolder;setOnClickListener{displayPrefs.edit().putString("mainWaypointFolder",waypointFolder).apply();renderWaypointList()} })
        waypoints.filter{it.group==waypointFolder}.forEach { wp ->
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(10, 8, 10, 8)
                setBackgroundColor(if (activeWaypoint?.id == wp.id) Color.rgb(35, 25, 0) else Color.rgb(18, 18, 18))
            }
            val text = TextView(this).apply {
                setTextColor(Color.WHITE)
                textSize = 17f
                text = "${wp.mark} ${wp.name}\n${displayCoordinate(wp.lat,true)} / ${displayCoordinate(wp.lon,false)}"
                setPadding(4, 2, 4, 8)
            }
            row.addView(text,LinearLayout.LayoutParams(-1,-2))
            val actions=LinearLayout(this).apply { orientation=LinearLayout.HORIZONTAL }
            val select=Button(this).apply {
                this.text=if(activeWaypoint?.id==wp.id) "選択中" else "目標"
                isEnabled=activeWaypoint?.id!=wp.id
                setOnClickListener { confirmTarget(wp) }
            }
            val edit=Button(this).apply {
                this.text="編集"
                contentDescription="${wp.name}を編集"
                setOnClickListener { editWaypoint(wp) }
            }
            val appearance=Button(this).apply {
                this.text="外観"
                setOnClickListener {
                    WaypointAppearanceDialog.show(this@MainActivity,wp.mark,wp.color) { mark,color ->
                        val changed=wp.copy(mark=mark,color=color)
                        val index=waypoints.indexOfFirst { it.id==wp.id }
                        if(index>=0) waypoints[index]=changed
                        if(activeWaypoint?.id==wp.id) activeWaypoint=changed
                        waypointStore.saveAll(waypoints);renderWaypointList();updateNavigationUi()
                        debug("WP appearance saved ${wp.id} / $color")
                    }
                }
            }
            val delete=Button(this).apply {
                this.text="削除"
                setOnClickListener {
                    library=library.copy(features=library.features.map { f -> if(wp.id in f.waypointIds) f.copy(coordinates=f.points(waypoints),waypointIds=emptyList()) else f })
                    waypoints.removeAll { it.id==wp.id }
                    waypointStore.saveLibrary(waypoints,library)
                    if(activeWaypoint?.id==wp.id) activeWaypoint=null
                    waypointStore.saveAll(waypoints);waypointStore.setActiveId(activeWaypoint?.id)
                    renderWaypointList();updateNavigationUi();debug("WP deleted ${wp.name}")
                }
            }
            listOf(select,edit,appearance,delete).forEach { button ->
                button.isAllCaps=false
                button.textSize=13f
                button.minHeight=(48*resources.displayMetrics.density).toInt()
                actions.addView(button,LinearLayout.LayoutParams(0,-2,1f))
            }
            row.addView(actions,LinearLayout.LayoutParams(-1,-2))
            b.waypointContainer.addView(row,LinearLayout.LayoutParams(-1,-2).apply {
                bottomMargin=(6*resources.displayMetrics.density).toInt()
            })
        }
    }

    private fun exportGpx(source: java.io.File = GpsLoggingService.trackFile(this)) {
        try {
            val file = GpxExporter.export(this, waypoints, source)
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "application/gpx+xml"
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(intent, "GPXを保存・共有"))
            debug("GPX exported ${file.absolutePath}")
        } catch (e: Exception) {
            debug("GPX export error ${e.message}")
            Toast.makeText(this, "GPX保存に失敗しました: ${e.message}", Toast.LENGTH_LONG).show()
        }
    }

    private fun clearTrack() {
        if (running) {
            Toast.makeText(this, "記録を停止してから削除してください", Toast.LENGTH_SHORT).show()
            return
        }
        GpsLoggingService.trackFile(this).delete()
        getSharedPreferences("tripCounter",MODE_PRIVATE).edit().clear().apply()
        mapPanel?.clearTrack()
        pointCount = 0
        updateStatusUi()
        debug("Track data cleared")
        Toast.makeText(this, "記録データを削除しました", Toast.LENGTH_SHORT).show()
    }

    override fun onSensorChanged(event: SensorEvent) {
        val timestamp = event.timestamp / 1_000_000L
        when (event.sensor.type) {
            Sensor.TYPE_ROTATION_VECTOR, Sensor.TYPE_GEOMAGNETIC_ROTATION_VECTOR -> {
                compassAccuracy = event.accuracy
                magneticSampleAt = timestamp
                val matrix = FloatArray(9)
                SensorManager.getRotationMatrixFromVector(matrix, event.values)
                updateMagneticHeading(matrix)
                return
            }
            Sensor.TYPE_ACCELEROMETER -> {
                accelSampleAt = timestamp
                accel = event.values.clone()
                haveAccel = true
            }
            Sensor.TYPE_MAGNETIC_FIELD -> {
                compassAccuracy = event.accuracy
                magneticSampleAt = timestamp
                magnetic = event.values.clone()
                haveMagnetic = true
            }
        }
        if (rotationVectorAvailable || !haveAccel || !haveMagnetic) return
        val rotation = FloatArray(9)
        val inclination = FloatArray(9)
        if (!SensorManager.getRotationMatrix(rotation, inclination, accel, magnetic)) return
        updateMagneticHeading(rotation)
    }

    private fun updateMagneticHeading(rotation: FloatArray) {
        val remapped = FloatArray(9)
        @Suppress("DEPRECATION")
        val displayRotation = windowManager.defaultDisplay.rotation
        val axes = when (displayRotation) {
            Surface.ROTATION_90 -> SensorManager.AXIS_Y to SensorManager.AXIS_MINUS_X
            Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_X to SensorManager.AXIS_MINUS_Y
            Surface.ROTATION_270 -> SensorManager.AXIS_MINUS_Y to SensorManager.AXIS_X
            else -> SensorManager.AXIS_X to SensorManager.AXIS_Y
        }
        SensorManager.remapCoordinateSystem(rotation, axes.first, axes.second, remapped)
        val orientation = FloatArray(3)
        SensorManager.getOrientation(remapped, orientation)
        val raw = NavigationUtils.normalize360(Math.toDegrees(orientation[0].toDouble()))
        magneticHeading = magneticHeading?.let { previous ->
            val delta = NavigationUtils.normalize180(raw - previous)
            NavigationUtils.normalize360(previous + delta * 0.35)
        } ?: raw
        updateNavigationUi()
        updateMap()
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
        if(sensor?.type==Sensor.TYPE_MAGNETIC_FIELD) compassAccuracy=accuracy
        debug("Sensor accuracy type=${sensor?.type} accuracy=$accuracy")
    }

    private fun debug(message: String) {
        val line = "[${java.text.SimpleDateFormat("HH:mm:ss", java.util.Locale.JAPAN).format(java.util.Date())}] $message"
        Log.d("SailingGpsLogger", line)
        logBuffer.addLast(line)
        while (logBuffer.size > 18) logBuffer.removeFirst()
        b.tvLog.text = logBuffer.joinToString("\n")
    }
}

