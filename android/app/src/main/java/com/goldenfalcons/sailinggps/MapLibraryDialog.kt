package com.goldenfalcons.sailinggps

import android.content.Context
import android.widget.*
import androidx.appcompat.app.AlertDialog

/** Library operations are separate from target selection and GPS recording. */
class MapLibraryDialog(private val context: Context, private val points: () -> List<Waypoint>,
    private val state: () -> MapLibrary, private val save: (List<Waypoint>, MapLibrary) -> Unit,
    private val export: (List<Waypoint>, List<MapFeature>, String) -> Unit, private val importFile: (() -> Unit) -> Unit) {
    private fun menu(title: String, actions: List<Pair<String,()->Unit>>) { AlertDialog.Builder(context).setTitle(title).setItems(actions.map{it.first}.toTypedArray()){_,i->actions[i].second()}.setNegativeButton("閉じる",null).show() }
    private fun groups() = (state().groups+points().map{it.group}+state().features.map{it.group}).filter{it.isNotBlank()}.distinct().sorted()
    fun show() = show(emptySet(), "全件", "", "")
    private fun show(selection: Set<String>, initialScope: String, initialExportGroup: String, initialDestination: String) {
        if (BuildConfig.DEBUG && (context as? android.app.Activity)?.intent?.getBooleanExtra("previewCircleEditor", false) == true) {
            editFeature(points().firstOrNull()?.let { MapFeature(name = it.name, kind = "circle", waypointIds = listOf(it.id)) }, "circle")
            return
        }
        fun dp(value: Int) = (value * context.resources.displayMetrics.density).toInt()
        val dialog = android.app.Dialog(context)
        val orange = 0xffff9f0a.toInt()
        val white = android.graphics.Color.WHITE
        val muted = 0xffaeaeb2.toInt()
        val root = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            background = android.graphics.drawable.GradientDrawable().apply {
                setColor(0xff1c1c1e.toInt()); cornerRadius = dp(22).toFloat()
            }
            clipToOutline = true
        }
        fun label(value: String, color: Int, size: Float) = TextView(context).apply {
            text = value; textSize = size; setTextColor(color)
        }
        fun button(value: String, block: () -> Unit) = androidx.appcompat.widget.AppCompatButton(context).apply {
            text = value; textSize = 15f; isAllCaps = false
            background = null; backgroundTintList = null
            setTextColor(orange); minWidth = 0; minHeight = dp(44)
            setPadding(dp(8), 0, dp(8), 0)
            setOnClickListener { block() }
        }
        val header = LinearLayout(context).apply {
            gravity = android.view.Gravity.END
            setPadding(dp(12), dp(8), dp(12), 0)
            addView(button("閉じる") { dialog.dismiss() }.apply {
                background = android.graphics.drawable.RippleDrawable(
                    android.content.res.ColorStateList.valueOf(0x26ffffff),
                    android.graphics.drawable.GradientDrawable().apply {
                        setColor(0xff3a3a3c.toInt()); cornerRadius = dp(22).toFloat()
                    }, null
                )
                setPadding(dp(14), 0, dp(14), 0)
            })
        }
        root.addView(header)
        root.addView(label("地点・グループ・エリア", white, 29f).apply {
            setTypeface(null, android.graphics.Typeface.BOLD)
            setPadding(dp(18), 0, dp(18), dp(8))
        })
        val content = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), 0, dp(16), dp(20))
        }
        fun section(title: String, build: LinearLayout.() -> Unit) {
            content.addView(label(title, muted, 13f).apply { setPadding(dp(8), dp(14), 0, dp(6)) })
            content.addView(LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                background = android.graphics.drawable.GradientDrawable().apply {
                    setColor(0xff2c2c2e.toInt()); cornerRadius = dp(16).toFloat()
                }
                setPadding(dp(6), dp(2), dp(6), dp(2))
                build()
            }, LinearLayout.LayoutParams(-1, -2))
        }
        fun LinearLayout.textButton(title: String, action: () -> Unit) {
            addView(button(title, action).apply { gravity = android.view.Gravity.CENTER_VERTICAL or android.view.Gravity.START },
                LinearLayout.LayoutParams(-1, -2))
        }
        fun LinearLayout.actions(vararg items: Pair<String, () -> Unit>, weights: List<Float> = emptyList()) {
            addView(LinearLayout(context).apply {
                gravity = android.view.Gravity.CENTER_VERTICAL
                for ((index, item) in items.withIndex()) {
                    val (title, action) = item
                    addView(button(title, action), LinearLayout.LayoutParams(0, -2, weights.getOrElse(index) { 1f }))
                }
            }, LinearLayout.LayoutParams(-1, -2))
        }
        var scope = initialScope
        var exportGroup = initialExportGroup
        var destination = initialDestination.takeIf { it in groups() } ?: groups().firstOrNull().orEmpty()
        val selectedIds = selection.intersect(points().map { it.id }.toSet()).toMutableSet()
        fun refresh() {
            dialog.dismiss()
            show(selectedIds, scope, exportGroup, destination)
        }
        fun output(format: String) {
            val exportScope = when (scope) {
                "グループ" -> MapExportSelection.Scope.GROUP
                "選択した地点" -> MapExportSelection.Scope.SELECTED
                else -> MapExportSelection.Scope.ALL
            }
            val result = MapExportSelection.select(points(), state().features, exportScope, exportGroup,
                selectedIds, pointsOnly = format == "json")
            export(result.waypoints, result.features, format)
        }
        section("インポート") {
            textButton("KMZ / KML / JSONを取り込む") { importFile { if (dialog.isShowing) refresh() } }
            addView(label("コンパス55のKMZを選べます。既存の地点は残して追加します。", muted, 13f).apply {
                setPadding(dp(8), 0, dp(8), dp(10))
            })
        }
        section("エクスポート") {
            val scopeButton = button("対象：${if (scope == "グループ") exportGroup else scope}  ⌄") {}
            scopeButton.gravity = android.view.Gravity.START or android.view.Gravity.CENTER_VERTICAL
            scopeButton.setOnClickListener {
                val options = listOf("全件", "グループ", "選択した地点")
                menu("対象", options.map { option ->
                    option to {
                        val names = (listOf(MapExportSelection.MAIN_FOLDER) + groups().map(MapExportSelection::folderName)).distinct()
                        if (option != "グループ") { scope = option; scopeButton.text = "対象：$scope  ⌄" }
                        else menu("グループ", names.map { g ->
                            g to {
                                scope = option; exportGroup = g
                                scopeButton.text = "対象：$g  ⌄"
                            }
                        })
                    }
                })
            }
            addView(scopeButton)
            actions("KMZ" to { output("kmz") }, "KML" to { output("kml") }, "JSON・地点のみ" to { output("json") },
                weights = listOf(1f, 1f, 1.6f))
        }
        var updateMoveButton: () -> Unit = {}
        section("グループ") {
            val groupName = EditText(context).apply {
                hint = "新しいグループ名"; textSize = 16f; setSingleLine(); setTextColor(white); setHintTextColor(muted)
            }
            addView(LinearLayout(context).apply {
                addView(groupName, LinearLayout.LayoutParams(0, -2, 1f))
                addView(button("追加") {
                    val name = groupName.text.toString().trim()
                    if (name.isNotEmpty()) {
                        save(points(), state().copy(groups = (state().groups + name).distinct()))
                        refresh()
                    }
                })
            })
            for (g in groups()) addView(LinearLayout(context).apply {
                addView(androidx.appcompat.widget.SwitchCompat(context).apply {
                    text = "$g (${points().count { it.group == g }})"; setTextColor(white)
                    minHeight = dp(44)
                    isChecked = g !in state().hiddenGroups
                    setOnCheckedChangeListener { _, shown ->
                        val hidden = state().hiddenGroups
                        save(points(), state().copy(hiddenGroups = if (shown) hidden - g else hidden + g))
                    }
                }, LinearLayout.LayoutParams(0, -2, 1f))
                addView(button("⋯") { groupActions(g, ::refresh) }.apply { contentDescription = "$g の操作" })
            })
            val destinationButton = button("選択した地点の移動先：${destination.ifEmpty { "—" }}") {}
            destinationButton.setOnClickListener {
                menu("選択した地点の移動先", groups().map { g -> g to {
                    destination = g; destinationButton.text = "選択した地点の移動先：$g"; updateMoveButton()
                } })
            }
            addView(destinationButton)
            val moveButton = button("") {
                if (destination in groups() && selectedIds.isNotEmpty()) {
                    save(points().map { if (it.id in selectedIds) it.copy(group = destination) else it }, state())
                    refresh()
                }
            }.apply { gravity = android.view.Gravity.CENTER_VERTICAL or android.view.Gravity.START }
            addView(moveButton, LinearLayout.LayoutParams(-1, -2))
            updateMoveButton = {
                moveButton.text = "選択した${selectedIds.size}地点を移動"
                moveButton.isEnabled = destination in groups() && selectedIds.isNotEmpty()
                moveButton.alpha = if (moveButton.isEnabled) 1f else 0.5f
            }
            updateMoveButton()
        }
        section("エリア・直線") {
            actions("円" to { editFeature(null, "circle", ::refresh) },
                "囲み" to { editFeature(null, "area", ::refresh) },
                "直線" to { editFeature(null, "line", ::refresh) })
            for (feature in state().features) addView(LinearLayout(context).apply {
                gravity = android.view.Gravity.CENTER_VERTICAL
                addView(button(feature.name) { editFeature(feature, feature.kind, ::refresh) },
                    LinearLayout.LayoutParams(0, -2, 1f))
                addView(androidx.appcompat.widget.SwitchCompat(context).apply {
                    contentDescription = "${feature.name}を表示"; isChecked = feature.visible
                    setOnCheckedChangeListener { _, visible ->
                        save(points(), state().copy(features = state().features.map { if (it.id == feature.id) it.copy(visible = visible) else it }))
                    }
                })
                addView(button("削除") {
                    AlertDialog.Builder(context).setTitle("${feature.name}を削除しますか？")
                        .setPositiveButton("削除") { _, _ ->
                            save(points(), state().copy(features = state().features.filterNot { it.id == feature.id }))
                            refresh()
                        }.setNegativeButton("キャンセル", null).show()
                })
            })
        }
        section("地点を選択（出力・所属変更用）") {
            for (waypoint in points()) addView(androidx.appcompat.widget.AppCompatCheckBox(context).apply {
                text = "${waypoint.name}   ${MapExportSelection.folderName(waypoint.group)}"; setTextColor(white); minHeight = dp(44)
                isChecked = waypoint.id in selectedIds
                setOnCheckedChangeListener { _, checked ->
                    if (checked) selectedIds.add(waypoint.id) else selectedIds.remove(waypoint.id)
                    updateMoveButton()
                }
            })
        }
        root.addView(ScrollView(context).apply { addView(content) }, LinearLayout.LayoutParams(-1, 0, 1f))
        dialog.setContentView(root)
        dialog.show()
        if (BuildConfig.DEBUG) {
            root.viewTreeObserver.addOnGlobalLayoutListener(object : android.view.ViewTreeObserver.OnGlobalLayoutListener {
                override fun onGlobalLayout() {
                    if (!root.isShown || root.width <= 0 || content.width <= 0) return
                    root.viewTreeObserver.removeOnGlobalLayoutListener(this)
                    android.util.Log.d("SailingUiBounds", "MAP_LIBRARY rendered")
                }
            })
        }
        dialog.window?.apply {
            setBackgroundDrawableResource(android.R.color.black)
            setLayout(-1, -1)
            statusBarColor = android.graphics.Color.BLACK
            navigationBarColor = android.graphics.Color.BLACK
            androidx.core.view.WindowInsetsControllerCompat(this, decorView).isAppearanceLightStatusBars = false
        }
    }
    private fun textInput(title: String, initial: String="", done:(String)->Unit) {
        val input=EditText(context).apply{setText(initial);setSingleLine(true)}
        val d=AlertDialog.Builder(context).setTitle(title).setView(input).setPositiveButton("保存",null).setNegativeButton("キャンセル",null).create()
        d.setOnShowListener { d.getButton(-1).setOnClickListener { val name=input.text.toString().trim();if(name.isBlank())input.error="入力してください" else {done(name);d.dismiss()} } };d.show()
    }
    private fun groupActions(g: String, refresh: () -> Unit) = menu(g, listOf(
        "名前を変更" to {
            textInput("グループ名", g) { name ->
                val library = state()
                save(points().map { if (it.group == g) it.copy(group = name) else it }, library.copy(
                    groups = (groups().filterNot { it == g } + name).distinct(),
                    hiddenGroups = library.hiddenGroups.map { if (it == g) name else it }.toSet(),
                    features = library.features.map { if (it.group == g) it.copy(group = name) else it }))
                refresh()
            }
        },
        "削除・地点はメインフォルダへ" to {
            AlertDialog.Builder(context).setTitle("グループを削除しますか？")
                .setMessage("地点と図形はメインフォルダへ移します。")
                .setNegativeButton("キャンセル", null)
                .setPositiveButton("グループを削除") { _, _ ->
                    val library = state()
                    save(points().map { if (it.group == g) it.copy(group = MapExportSelection.MAIN_FOLDER) else it },
                        library.copy(groups = groups().filterNot { it == g },
                            hiddenGroups = library.hiddenGroups - g,
                            features = library.features.map { if (it.group == g) it.copy(group = "") else it }))
                    refresh()
                }.show()
        }
    ))
    private fun editFeature(original: MapFeature?, kind: String, onSaved: () -> Unit = {}) {
        val title = when (kind) { "circle" -> "円エリア"; "area" -> "囲みエリア"; else -> "地点間の直線" }
        val dialog = androidx.appcompat.app.AppCompatDialog(context)
        val orange = 0xffff9f0a.toInt()
        val white = 0xfff2f2f7.toInt()
        val muted = 0xffb3b3b7.toInt()
        fun dp(value: Int) = (value * context.resources.displayMetrics.density).toInt()
        fun button(label: String, action: () -> Unit) = Button(context).apply {
            text = label
            isAllCaps = false
            background = null
            minimumHeight = dp(48)
            minWidth = 0
            minimumWidth = 0
            setTextColor(orange)
            setPadding(dp(12), 0, dp(12), 0)
            setOnClickListener { action() }
        }
        fun label(text: String, color: Int = white, size: Float = 15f) = TextView(context).apply {
            this.text = text
            textSize = size
            setTextColor(color)
            setPadding(dp(12), dp(7), dp(12), dp(7))
        }
        fun field(description: String, value: String) = EditText(context).apply {
            hint = description
            contentDescription = description
            setText(value)
            setSingleLine(true)
            background = null
            setTextColor(white)
            setHintTextColor(muted)
            minimumHeight = dp(48)
            setPadding(dp(12), 0, dp(12), 0)
        }
        fun pill(fill: Int, radiusDp: Int = 22) = android.graphics.drawable.GradientDrawable().apply {
            setColor(fill)
            cornerRadius = dp(radiusDp).toFloat()
        }
        fun toolbarButton(label: String, action: () -> Unit) = button(label, action).apply {
            backgroundTintList = null
            background = android.graphics.drawable.RippleDrawable(
                android.content.res.ColorStateList.valueOf(0x26ffffff),
                pill(0xff3a3a3c.toInt()), null
            )
        }
        val name = field("名前", original?.name ?: title)
        val radiusValue = (original?.radius ?: 200.0).takeIf { it.isFinite() } ?: 200.0
        val radius = field("半径", java.math.BigDecimal.valueOf(radiusValue).stripTrailingZeros().toPlainString()).apply {
            inputType = android.text.InputType.TYPE_CLASS_NUMBER or android.text.InputType.TYPE_NUMBER_FLAG_DECIMAL
            gravity = android.view.Gravity.CENTER_VERTICAL or android.view.Gravity.END
        }
        var color = original?.color ?: "#00AAFF"
        val unitNames = listOf("m", "km", "nm")
        val factors = listOf(1.0, 1000.0, 1852.0)
        var unitIndex = 0
        val folders = (listOf("メインフォルダ") + groups()).distinct()
        fun folderName(group: String?) = group.orEmpty().ifBlank { "メインフォルダ" }
        var group = folderName(original?.group)
        val savedFolder = context.getSharedPreferences("display", Context.MODE_PRIVATE).getString("mainWaypointFolder", null)
        var ids = original?.waypointIds.orEmpty()
        var coordinates = original?.coordinates.orEmpty().takeIf { ids.isEmpty() }.orEmpty()
        var pointFolder = savedFolder?.takeIf { it in folders }
            ?: points().firstOrNull { it.id in ids }?.let { folderName(it.group) } ?: folders.first()
        val selection = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
        val chosen = label("", muted, 13f)
        val preview = org.osmdroid.views.MapView(context).apply {
            setTileSource(org.osmdroid.tileprovider.tilesource.TileSourceFactory.MAPNIK)
            setMultiTouchControls(true)
            layoutParams = LinearLayout.LayoutParams(-1, dp(240))
            setOnTouchListener { view, event ->
                view.parent?.requestDisallowInterceptTouchEvent(event.action != android.view.MotionEvent.ACTION_UP &&
                    event.action != android.view.MotionEvent.ACTION_CANCEL)
                false
            }
        }
        var detached = false
        var redrawToken = 0
        fun drawPreview() {
            val token = ++redrawToken
            val nodes = points()
            val selected = nodes.filter { it.id in ids }
            val visible = selected.ifEmpty { nodes.filter { folderName(it.group) == pointFolder } }
            val meters = ((radius.text.toString().toDoubleOrNull() ?: 0.0) * factors[unitIndex]).coerceIn(0.0, 1_000_000.0)
            val shape = MapFeature(name = "preview", kind = kind, waypointIds = ids, coordinates = coordinates, radius = meters)
            val boundary = shape.boundary(nodes).map { org.osmdroid.util.GeoPoint(it.lat, it.lon) }
            val stroke = runCatching { android.graphics.Color.parseColor(color) }.getOrDefault(0xff00aaff.toInt())
            preview.overlays.clear()
            if (boundary.size >= 3 && kind != "line") {
                preview.overlays.add(org.osmdroid.views.overlay.Polygon(preview).apply {
                    setPoints(boundary)
                    outlinePaint.color = stroke
                    fillPaint.color = (stroke and 0xffffff) or 0x40000000
                    outlinePaint.strokeWidth = dp(3).toFloat()
                })
            } else if (boundary.size >= 2) {
                preview.overlays.add(org.osmdroid.views.overlay.Polyline(preview).apply {
                    setPoints(boundary)
                    outlinePaint.color = stroke
                    outlinePaint.strokeWidth = dp(3).toFloat()
                })
            }
            val markerPoints = visible.map { point ->
                org.osmdroid.util.GeoPoint(point.lat, point.lon).also { geo ->
                    preview.overlays.add(org.osmdroid.views.overlay.Marker(preview).apply {
                        position = geo
                        this.title = point.name
                    })
                }
            }
            val bounds = (boundary + markerPoints).distinct()
            preview.post {
                if (detached || token != redrawToken) return@post
                if (bounds.size > 1 && preview.width > dp(64) && preview.height > dp(64)) {
                    preview.zoomToBoundingBox(org.osmdroid.util.BoundingBox.fromGeoPoints(bounds), false, dp(28), 17.0, null)
                } else if (bounds.isNotEmpty()) {
                    preview.controller.setZoom(16.0)
                    preview.controller.setCenter(bounds.first())
                }
                preview.invalidate()
            }
        }
        fun renderPoints() {
            chosen.text = "選択済み: ${ids.size}地点。フォルダを切り替えても選択は残ります。" +
                if (coordinates.isNotEmpty()) "\n取り込み済みの座標を維持しています。地点を選ぶと結び直します。" else ""
            selection.removeAllViews()
            points().filter { folderName(it.group) == pointFolder }.forEach { point ->
                val order = ids.indexOf(point.id)
                selection.addView(button((if (order < 0) "○" else "${order + 1}.") + "  " + point.name) {
                    ids = when {
                        point.id in ids -> ids.filterNot { it == point.id }
                        kind == "circle" -> listOf(point.id).also { name.setText(point.name) }
                        else -> ids + point.id
                    }
                    if (ids.isNotEmpty()) coordinates = emptyList()
                    renderPoints()
                }.apply {
                    gravity = android.view.Gravity.CENTER_VERTICAL or android.view.Gravity.START
                    isSelected = order >= 0
                }, LinearLayout.LayoutParams(-1, -2))
            }
            if (selection.childCount == 0) selection.addView(label("このフォルダにウェイポイントはありません", muted, 13f))
            drawPreview()
        }
        fun folderButton(caption: String, current: () -> String, set: (String) -> Unit): Button {
            val control = button("$caption　${current()}　▾") {}
            control.gravity = android.view.Gravity.CENTER_VERTICAL or android.view.Gravity.START
            control.setOnClickListener {
                AlertDialog.Builder(context).setTitle(caption)
                    .setSingleChoiceItems(folders.toTypedArray(), folders.indexOf(current())) { picker, index ->
                        set(folders[index])
                        control.text = "$caption　${current()}　▾"
                        picker.dismiss()
                    }.setNegativeButton("キャンセル", null).show()
            }
            return control
        }
        val body = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(5), dp(16), dp(20))
            isFocusableInTouchMode = true
        }
        fun section(caption: String?, block: LinearLayout.() -> Unit) {
            if (caption != null) body.addView(label(caption, muted, 13f).apply { setPadding(dp(6), dp(16), dp(6), dp(6)) })
            body.addView(LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                background = android.graphics.drawable.GradientDrawable().apply {
                    setColor(0xff2c2c2e.toInt())
                    cornerRadius = dp(16).toFloat()
                }
                clipToOutline = true
                block()
            }, LinearLayout.LayoutParams(-1, -2))
        }
        section(null) {
            addView(name)
            if (kind == "circle") {
                addView(LinearLayout(context).apply {
                    gravity = android.view.Gravity.CENTER_VERTICAL
                    addView(label("半径"))
                    addView(radius, LinearLayout.LayoutParams(0, -2, 1f))
                })
                val units = LinearLayout(context).apply {
                    background = pill(0xff3a3a3c.toInt())
                    setPadding(dp(5), 0, dp(5), 0)
                }
                val controls = unitNames.map { unit ->
                    button(unit) {}.also { units.addView(it, LinearLayout.LayoutParams(0, -2, 1f)) }
                }
                fun highlight() = controls.forEachIndexed { i, control ->
                    control.isSelected = i == unitIndex
                    control.setTextColor(white)
                    control.backgroundTintList = null
                    control.background = if (i == unitIndex) android.graphics.drawable.InsetDrawable(
                        pill(0xff68686c.toInt()), 0, dp(7), 0, dp(7)
                    ) else null
                }
                controls.forEachIndexed { index, control -> control.setOnClickListener {
                    val meters = radius.text.toString().toDoubleOrNull()?.times(factors[unitIndex])
                    unitIndex = index
                    if (meters != null) radius.setText(java.math.BigDecimal.valueOf(meters / factors[unitIndex]).stripTrailingZeros().toPlainString())
                    highlight()
                    drawPreview()
                } }
                highlight()
                addView(units, LinearLayout.LayoutParams(-1, -2).apply {
                    marginStart = dp(12)
                    marginEnd = dp(12)
                })
            }
            val colorButton = button("色　$color") {}
            colorButton.setOnClickListener {
                WaypointAppearanceDialog.show(context, "●", color, colorOnly = true) { _, picked ->
                    color = picked
                    colorButton.text = "色　$color"
                    drawPreview()
                }
            }
            addView(colorButton.apply { gravity = android.view.Gravity.CENTER_VERTICAL or android.view.Gravity.START })
            addView(folderButton("グループ", { group }) { group = it })
        }
        section("作成中の地図") {
            addView(preview)
            addView(label("選択順に結びます。保存するまでは仮表示です。", muted, 13f))
        }
        section(if (kind == "circle") "中心を1地点選択" else "結ぶ順に地点を選択") {
            addView(folderButton("地点のフォルダ", { pointFolder }) { pointFolder = it; renderPoints() })
            addView(chosen)
            addView(selection)
        }
        val error = label("", 0xffff6961.toInt(), 14f)
        body.addView(error)
        val toolbar = LinearLayout(context).apply {
            gravity = android.view.Gravity.CENTER_VERTICAL
            setPadding(dp(16), dp(6), dp(16), 0)
            addView(toolbarButton("キャンセル") { dialog.dismiss() })
            addView(android.view.View(context), LinearLayout.LayoutParams(0, dp(1), 1f))
            addView(toolbarButton("保存") {
                runCatching {
                    val center = points().firstOrNull { it.id == ids.firstOrNull() }
                    val meters = if (kind == "circle") (radius.text.toString().toDoubleOrNull() ?: Double.NaN) * factors[unitIndex]
                        else original?.radius ?: 200.0
                    val feature = MapFeature(
                        id = original?.id ?: java.util.UUID.randomUUID().toString(),
                        name = (if (kind == "circle") center?.name else null) ?: name.text.toString().trim(),
                        kind = kind,
                        waypointIds = ids,
                        coordinates = coordinates,
                        radius = meters,
                        color = color,
                        group = if (group == "メインフォルダ" && original?.group.isNullOrBlank()) "" else group,
                        visible = original?.visible ?: true
                    )
                    feature.validate()
                    val saved = state().features
                    val next = if (saved.any { it.id == feature.id }) saved.map { if (it.id == feature.id) feature else it }
                        else saved + feature
                    save(points(), state().copy(features = next))
                    dialog.dismiss()
                    onSaved()
                }.onFailure { error.text = it.message ?: "地点数・半径・名前を確認してください。" }
            })
        }
        val root = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            background = pill(0xff1c1c1e.toInt())
            clipToOutline = true
            isFocusableInTouchMode = true
            addView(toolbar)
            addView(ScrollView(context).apply {
                isFillViewport = true
                addView(LinearLayout(context).apply {
                    orientation = LinearLayout.VERTICAL
                    addView(label(title, white, 30f).apply { setTypeface(null, android.graphics.Typeface.BOLD) })
                    addView(body)
                })
            }, LinearLayout.LayoutParams(-1, 0, 1f))
        }
        val frame = FrameLayout(context).apply {
            setBackgroundColor(android.graphics.Color.BLACK)
            addView(root, FrameLayout.LayoutParams(-1, -1))
        }
        radius.addTextChangedListener(object : android.text.TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) { drawPreview() }
            override fun afterTextChanged(s: android.text.Editable?) {}
        })
        dialog.supportRequestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
        dialog.setContentView(frame)
        dialog.setOnDismissListener { detached = true; preview.onPause(); preview.onDetach() }
        dialog.window?.apply {
            setBackgroundDrawableResource(android.R.color.black)
            setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE or
                android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN)
            androidx.core.view.WindowCompat.setDecorFitsSystemWindows(this, false)
            val controller = androidx.core.view.WindowCompat.getInsetsController(this, frame)
            controller.isAppearanceLightStatusBars = false
            controller.isAppearanceLightNavigationBars = false
        }
        androidx.core.view.ViewCompat.setOnApplyWindowInsetsListener(frame) { view, insets ->
            val inset = insets.getInsets(androidx.core.view.WindowInsetsCompat.Type.systemBars() or
                androidx.core.view.WindowInsetsCompat.Type.displayCutout() or androidx.core.view.WindowInsetsCompat.Type.ime())
            view.setPadding(inset.left, inset.top, inset.right, inset.bottom)
            insets
        }
        dialog.show()
        dialog.window?.setLayout(-1, -1)
        preview.onResume()
        root.requestFocus()
        renderPoints()
        androidx.core.view.ViewCompat.requestApplyInsets(frame)
    }
}
