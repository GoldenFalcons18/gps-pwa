package com.goldenfalcons.sailinggps

import android.Manifest
import android.app.Activity
import android.content.*
import android.os.Build
import android.provider.Settings
import androidx.appcompat.app.AlertDialog
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat

/** Each change persists immediately, and the instrument screen reads the same preferences. */
class DetailedSettings(private val activity:Activity,private val library:MapLibrary,private val folders:List<String>,
    private val currentFolder:String,private val gpsStatus:String,private val openOfflineMap:()->Unit = {},
    private val onModeSelected:(Int)->Unit = {},private val refresh:()->Unit) {
    private val prefs=activity.getSharedPreferences("display",Context.MODE_PRIVATE)
    private var returnPage: (() -> Unit)? = null
    private val speedUnitLabels = listOf("knot / nm", "km/h / m・km")
    private fun speedUnitIndex() = if (bool("metricUnits", false)) 1 else 0
    private fun menu(title:String,items:List<Pair<String,()->Unit>>) {
        val parent = returnPage
        menuSections(title, listOf("" to items.map { (caption, action) -> caption to { action(); parent?.invoke(); Unit } }), back = parent, page = null)
    }
    private val switches = java.util.WeakHashMap<() -> Unit, Pair<Boolean, (Boolean) -> Unit>>()
    private fun switchRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit): Pair<String, () -> Unit> {
        val token: () -> Unit = { checked; Unit }
        switches[token] = checked to onChange
        return label to token
    }
    private fun valueText(key: String, values: List<String>, labels: List<String>, fallback: String): String =
        labels.getOrElse(values.indexOf(prefs.getString(key, fallback))) { labels.first() }
    private fun menuSections(
        title: String,
        sections: List<Pair<String, List<Pair<String, () -> Unit>>>>,
        readOnly: Set<String> = emptySet(),
        enabled: Map<String, () -> Boolean> = emptyMap(),
        back: (() -> Unit)? = null,
        page: (() -> Unit)? = null
    ) {
        val sheet=androidx.appcompat.app.AppCompatDialog(activity)
        returnPage = page
        val density=activity.resources.displayMetrics.density
        val root=android.widget.LinearLayout(activity).apply {
            orientation=android.widget.LinearLayout.VERTICAL
            background = android.graphics.drawable.GradientDrawable().apply {
                setColor(0xff1c1c1e.toInt()); cornerRadius = 22 * density
            }
            clipToOutline = true
        }
        val frame = android.widget.FrameLayout(activity).apply {
            setBackgroundColor(android.graphics.Color.BLACK)
            addView(root, android.widget.FrameLayout.LayoutParams(-1, -1))
        }
        val header=android.widget.LinearLayout(activity).apply {
            orientation=android.widget.LinearLayout.HORIZONTAL
            gravity=android.view.Gravity.CENTER_VERTICAL
            setPadding((20*density).toInt(),(10*density).toInt(),(20*density).toInt(),(10*density).toInt())
        }
        fun toolbarButton(label: String, action: () -> Unit) = android.widget.Button(activity).apply {
            text = label; textSize = 16f; isAllCaps = false; minimumHeight = (44*density).toInt()
            setTextColor(0xffff9f0a.toInt())
            backgroundTintList = null
            background = android.graphics.drawable.RippleDrawable(
                android.content.res.ColorStateList.valueOf(0x26ffffff),
                android.graphics.drawable.GradientDrawable().apply {
                    setColor(0xff3a3a3c.toInt()); cornerRadius = 22 * density
                }, null
            )
            setOnClickListener { action() }
        }
        if (back != null) header.addView(toolbarButton("‹ 設定") { sheet.dismiss(); back() })
        header.addView(android.view.View(activity),android.widget.LinearLayout.LayoutParams(0,1,1f))
        header.addView(toolbarButton("完了") { sheet.dismiss() })
        if (back != null) sheet.setOnCancelListener { back() }
        root.addView(header)
        root.addView(android.widget.TextView(activity).apply {
            text=title; textSize=29f; setTextColor(android.graphics.Color.WHITE)
            setTypeface(null,android.graphics.Typeface.BOLD)
            setPadding((20*density).toInt(),0,(20*density).toInt(),(6*density).toInt())
        })
        val scroll=android.widget.ScrollView(activity).apply { isFillViewport = true }
        val content=android.widget.LinearLayout(activity).apply {
            orientation=android.widget.LinearLayout.VERTICAL
            setPadding((18*density).toInt(),(8*density).toInt(),(18*density).toInt(),(28*density).toInt())
        }
        val refreshEnabledRows = mutableListOf<() -> Unit>()
        sections.forEach { (sectionTitle,items) ->
            if(sectionTitle.isNotBlank()) content.addView(android.widget.TextView(activity).apply {
                text=sectionTitle;textSize=13f;setTextColor(android.graphics.Color.LTGRAY)
                setPadding((8*density).toInt(),(16*density).toInt(),(8*density).toInt(),(8*density).toInt())
            })
            val group=android.widget.LinearLayout(activity).apply {
                orientation=android.widget.LinearLayout.VERTICAL
                background=android.graphics.drawable.GradientDrawable().apply {
                    setColor(android.graphics.Color.rgb(44,44,46));cornerRadius=18*density
                }
                clipToOutline=true
            }
            items.forEachIndexed { index,item ->
                val toggle = switches[item.second]
                val row = if (toggle != null) {
                    androidx.appcompat.widget.SwitchCompat(activity).apply {
                        text = item.first
                        textSize = 16f
                        setTextColor(android.graphics.Color.WHITE)
                        minHeight = (52*density).toInt()
                        setPadding((16*density).toInt(), (6*density).toInt(), (16*density).toInt(), (6*density).toInt())
                        isChecked = toggle.first
                        val states = arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf())
                        thumbTintList = android.content.res.ColorStateList.valueOf(android.graphics.Color.WHITE)
                        trackTintList = android.content.res.ColorStateList(states, intArrayOf(0xffff9f0a.toInt(), 0xff636366.toInt()))
                        setOnCheckedChangeListener { _, checked ->
                            toggle.second(checked)
                            refreshEnabledRows.forEach { it() }
                        }
                    }
                } else if (item.first !in readOnly) {
                    val labelAndValue = item.first.trim().split("：", limit=2)
                    android.widget.LinearLayout(activity).apply {
                        gravity=android.view.Gravity.CENTER_VERTICAL
                        minimumHeight=(48*density).toInt()
                        setPadding((16*density).toInt(),(8*density).toInt(),(16*density).toInt(),(8*density).toInt())
                        addView(android.widget.TextView(activity).apply {
                            text=labelAndValue[0]; textSize=16f; setTextColor(android.graphics.Color.WHITE)
                        },android.widget.LinearLayout.LayoutParams(0,-2,1f))
                        val valueView = android.widget.TextView(activity).apply {
                            text=if(labelAndValue.size==2) labelAndValue[1]+"  ⌄" else "›"
                            textSize=if(labelAndValue.size==2) 14f else 20f
                            setTextColor(if(labelAndValue.size==2) 0xffff9f0a.toInt() else 0xff8e8e93.toInt())
                            maxWidth=(155*density).toInt()
                            gravity=android.view.Gravity.END
                        }
                        addView(valueView,android.widget.LinearLayout.LayoutParams(-2,-2))
                        contentDescription=item.first.trim()
                        setOnClickListener {
                            if (isEnabled && labelAndValue[0] == "単位") {
                                androidx.appcompat.widget.PopupMenu(activity, valueView).apply {
                                    speedUnitLabels.forEachIndexed { index, label ->
                                        menu.add(0, index, index, label)
                                    }
                                    menu.setGroupCheckable(0, true, true)
                                    menu.findItem(speedUnitIndex()).isChecked = true
                                    setOnMenuItemClickListener { option ->
                                        val index = option.itemId
                                        prefs.edit().putBoolean("metricUnits", index == 1).apply()
                                        valueView.text = speedUnitLabels[index] + "  ⌄"
                                        contentDescription = "単位：" + speedUnitLabels[index]
                                        refresh()
                                        true
                                    }
                                    show()
                                }
                            } else if (isEnabled) {
                                sheet.dismiss()
                                item.second()
                            }
                        }
                        val updateEnabled = {
                            isEnabled = enabled[item.first]?.invoke() ?: true
                            alpha = if (isEnabled) 1f else 0.48f
                            isFocusable = isEnabled
                        }
                        refreshEnabledRows += updateEnabled
                        updateEnabled()
                    }
                } else android.widget.TextView(activity).apply {
                    text=item.first;textSize=13f;setTextColor(android.graphics.Color.LTGRAY)
                    setPadding((16*density).toInt(),(8*density).toInt(),(16*density).toInt(),(10*density).toInt())
                }
                group.addView(row,android.widget.LinearLayout.LayoutParams(-1,-2))
                if (BuildConfig.DEBUG && item.first in setOf("速度・座標・時刻", "12時間表示")) {
                    row.addOnLayoutChangeListener { view, _, _, _, _, _, _, _, _ ->
                        val xy = IntArray(2); view.getLocationOnScreen(xy)
                        android.util.Log.d("SailingUiBounds", "ACTION label=${item.first} bounds=${xy[0]},${xy[1]},${xy[0] + view.width},${xy[1] + view.height}")
                    }
                }
                if(index<items.lastIndex) group.addView(android.view.View(activity).apply { setBackgroundColor(android.graphics.Color.rgb(58,58,60)) },
                    android.widget.LinearLayout.LayoutParams(-1,(1*density).toInt()).apply { leftMargin=(16*density).toInt();rightMargin=(16*density).toInt() })
            }
            content.addView(group)
        }
        scroll.addView(content)
        root.addView(scroll,android.widget.LinearLayout.LayoutParams(-1,0,1f))
        sheet.supportRequestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
        sheet.setContentView(frame)
        sheet.window?.let { window ->
            window.setBackgroundDrawable(android.graphics.drawable.ColorDrawable(android.graphics.Color.BLACK))
            androidx.core.view.WindowCompat.setDecorFitsSystemWindows(window, false)
            val bars = androidx.core.view.WindowCompat.getInsetsController(window, frame)
            bars.isAppearanceLightStatusBars = false
            bars.isAppearanceLightNavigationBars = false
            androidx.core.view.ViewCompat.setOnApplyWindowInsetsListener(frame) { view, insets ->
                val safe = insets.getInsets(androidx.core.view.WindowInsetsCompat.Type.systemBars() or androidx.core.view.WindowInsetsCompat.Type.displayCutout())
                view.setPadding(safe.left, safe.top, safe.right, safe.bottom)
                insets
            }
        }
        sheet.show()
        sheet.window?.setLayout(-1,-1)
        androidx.core.view.ViewCompat.requestApplyInsets(frame)
    }
    private fun message(title:String,text:String) {
        val sheet=com.google.android.material.bottomsheet.BottomSheetDialog(activity)
        val density=activity.resources.displayMetrics.density
        val column=android.widget.LinearLayout(activity).apply {
            orientation=android.widget.LinearLayout.VERTICAL
            setPadding((20*density).toInt(),(18*density).toInt(),(20*density).toInt(),(18*density).toInt())
            setBackgroundColor(android.graphics.Color.rgb(15,15,15))
        }
        column.addView(android.widget.TextView(activity).apply {
            this.text=title;textSize=22f;setTextColor(android.graphics.Color.WHITE)
            setTypeface(null,android.graphics.Typeface.BOLD);setPadding(0,0,0,(14*density).toInt())
        })
        column.addView(android.widget.TextView(activity).apply {
            this.text=text;textSize=16f;setTextColor(android.graphics.Color.LTGRAY)
            setPadding(0,0,0,(16*density).toInt())
        })
        column.addView(android.widget.Button(activity).apply { this.text="閉じる";isAllCaps=false;setOnClickListener { sheet.dismiss() } })
        sheet.setContentView(column)
        sheet.show()
        sheet.behavior.state=com.google.android.material.bottomsheet.BottomSheetBehavior.STATE_EXPANDED
    }
    private fun bool(key:String,default:Boolean=true)=prefs.getBoolean(key,default)
    private fun toggle(label: String, key: String, default: Boolean = true) = switchRow(label, bool(key, default)) { value ->
        prefs.edit().putBoolean(key, value).apply()
        if (key == "zoneEnabled" && value && Build.VERSION.SDK_INT >= 33)
            ActivityCompat.requestPermissions(activity, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 11)
        refresh()
    }
    private fun choice(title:String,key:String,labels:List<String>,values:List<String>,default:String) {
        val selected=prefs.getString(key,default)
        menu(title,labels.mapIndexed { index,label ->
            (if(values.getOrNull(index)==selected) "✓  " else "    ")+label to {
                prefs.edit().putString(key,values[index]).apply();refresh()
            }
        })
    }
    private fun booleanChoice(title:String,key:String,labels:List<String>,default:Boolean=false) {
        val selected=bool(key,default)
        menu(title,labels.mapIndexed { index,label ->
            val value=index==1
            (if(value==selected) "✓  " else "    ")+label to {
                prefs.edit().putBoolean(key,value).apply();refresh()
            }
        })
    }
    private fun numberInput(title:String,key:String,default:Int,min:Int,max:Int,unit:String) {
        val input=android.widget.EditText(activity).apply {
            inputType=android.text.InputType.TYPE_CLASS_NUMBER
            setText(prefs.getInt(key,default).toString())
            setSelection(text.length)
        }
        input.setPadding((20*activity.resources.displayMetrics.density).toInt(),0,(20*activity.resources.displayMetrics.density).toInt(),0)
        val parent = returnPage
        AlertDialog.Builder(activity).setTitle(title)
            .setMessage("値を数値で入力してください（$min〜$max$unit）")
            .setView(input)
            .setNegativeButton("キャンセル",null)
            .setPositiveButton("保存") { _, _ ->
                val value=input.text.toString().toIntOrNull()
                if(value==null) android.widget.Toast.makeText(activity,"数値を入力してください",android.widget.Toast.LENGTH_SHORT).show()
                else { prefs.edit().putInt(key,value.coerceIn(min,max)).apply();refresh() }
            }.create().apply { setOnDismissListener { parent?.invoke() }; show() }
    }
    private fun number(title:String,key:String,values:List<Int>,default:Int,unit:String) {
        val selected=prefs.getInt(key,default)
        menu(title,values.map { value ->
            (if(value==selected) "✓  " else "    ")+"$value$unit" to {
                prefs.edit().putInt(key,value).apply();refresh()
            }
        })
    }
    fun show() {
        val folder = prefs.getString("mainWaypointFolder", currentFolder)?.takeIf { it in folders } ?: currentFolder
        val version = "Sailing GPS ${BuildConfig.VERSION_NAME} · build ${BuildConfig.VERSION_CODE}"
        val gpsReadout = gpsStatus.ifBlank { "GPS精度 —" }
        val headingHelp = "OFFではGPS進行方位で追従します"
        menuSections("設定", listOf(
        "表示" to listOf(
            "単位：${speedUnitLabels[speedUnitIndex()]}" to {},
            "モード：${listOf("スピードメーター","ナビゲーション","セーリング","タイマー","シグナル","風・マーク記録").getOrElse(prefs.getInt("displayMode",0)) { "スピードメーター" }} " to {
                val labels=listOf("スピードメーター","ナビゲーション","セーリング","タイマー","シグナル","風・マーク記録")
                menuSections("モード選択", listOf("" to labels.mapIndexed { index, label ->
                    (if (prefs.getInt("displayMode", 0) == index) "✓  " else "    ") + label to {
                        onModeSelected(index); refresh()
                        if (index != 5) show()
                    }
                }), back = ::show)
            },
            switchRow("端末の向きで追従", !bool("preferGpsHeading", false)) { checked ->
                prefs.edit().putBoolean("preferGpsHeading", !checked).apply(); refresh()
            },
            headingHelp to {},
            "計器の方位：${if(bool("instrumentMagnetic",false)) "磁気コンパス・磁北" else "GPS進路・真北"}" to {
                booleanChoice("計器の方位","instrumentMagnetic",listOf("GPS進路・真北","磁気コンパス・磁北"))
            },
            "コンパス中央の表示：${if(prefs.getString("compassCenterMode","absolute")=="relative") "相対方位" else "絶対方位"}" to { choice("コンパス中央の表示","compassCenterMode",listOf("絶対方位","相対方位（左右）"),listOf("absolute","relative"),"absolute") },
            "地図の追従方位、計器の北基準、中央の方位表示は個別に選べます" to {}
        ),
        "詳細設定" to listOf(
            "速度・座標・時刻" to ::display,"セーリング" to ::sailing,"ナビゲーション" to ::navigation,"地図" to ::map,"ゾーンアラート" to ::zones
        ),
        "ウェイポイント" to listOf(
            "デフォルトの保存先：$folder" to { choice("デフォルトの保存先","mainWaypointFolder",folders,folders,folder) },
            "現在地WP・新規ウェイポイントの保存先：$folder" to {},
            "既存のウェイポイントは移動しません。個別の編集画面で保存フォルダを変更できます。" to {}
        ),
        "GPS" to listOf(gpsReadout to {}),
        "アプリ" to listOf(version to {})
        ), readOnly = setOf(gpsReadout, version, headingHelp,
            "地図の追従方位、計器の北基準、中央の方位表示は個別に選べます",
            "現在地WP・新規ウェイポイントの保存先：$folder",
            "既存のウェイポイントは移動しません。個別の編集画面で保存フォルダを変更できます。"
        ), page = ::show)
    }

    private fun display() {
        val thresholds = listOf("0", "0.5", "1.0")
        val speedLabels = listOf("補正なし", "0.5 knot未満", "1.0 knot未満")
        val coordinates = listOf("dm", "dd", "dms")
        val coordinateLabels = listOf("度分（35°19.0000′N）", "度（35.316667°N）", "度分秒（35°19′00.0″N）")
        val help = "低速補正は画面の速度表示だけに適用します。記録値は変更しません。"
        menuSections("速度・座標・時刻", listOf(
            "スピードメーター" to listOf(
                toggle("小数点を大きく表示", "largeDecimal"),
                "ゼロ速度として表示：${valueText("zeroSpeedThreshold", thresholds, speedLabels, "0")}" to {
                    choice("ゼロ速度として表示", "zeroSpeedThreshold", speedLabels, thresholds, "0")
                },
                help to {}
            ),
            "表示形式" to listOf(
                "座標：${valueText("coordinateFormat", coordinates, coordinateLabels, "dm")}" to {
                    choice("座標", "coordinateFormat", coordinateLabels, coordinates, "dm")
                },
                toggle("12時間表示", "twelveHourClock", false),
                toggle("画面を自動ロックしない", "keepScreenAwake", false)
            )
        ), readOnly = setOf(help), back = ::show, page = ::display)
    }
    private fun sailingSpeedInput() {
        val metric=bool("metricUnits",false)
        val factor=if(metric) 1.852 else 1.0
        val current=prefs.getFloat("sailingSpeedTargetKnots",5f).toDouble()*factor
        val unit=if(metric) "km/h" else "knot"
        val input=android.widget.EditText(activity).apply {
            inputType=android.text.InputType.TYPE_CLASS_NUMBER or android.text.InputType.TYPE_NUMBER_FLAG_DECIMAL
            setText("%.1f".format(java.util.Locale.US,current))
            setSelection(text.length)
        }
        val maxLabel="%.1f".format(java.util.Locale.US,100.0*factor)
        input.setPadding((20*activity.resources.displayMetrics.density).toInt(),0,(20*activity.resources.displayMetrics.density).toInt(),0)
        AlertDialog.Builder(activity).setTitle("目標速度")
            .setMessage("0〜"+maxLabel+" "+unit+" で入力")
            .setView(input)
            .setNegativeButton("キャンセル",null)
            .setPositiveButton("保存") { _, _ ->
                val value=input.text.toString().replace(',','.').toDoubleOrNull()
                if(value==null || !value.isFinite() || value<0) android.widget.Toast.makeText(activity,"0以上の数値を入力してください",android.widget.Toast.LENGTH_SHORT).show()
                else {
                    val knots=(value/factor).coerceIn(0.0,100.0)
                    prefs.edit().putFloat("sailingSpeedTargetKnots",knots.toFloat()).apply()
                    refresh()
                }
            }.create().apply { setOnDismissListener { sailing() }; show() }
    }
    private fun sailing() {
        val speedColoring = bool("sailingSpeedHighlightEnabled", false)
        val metric = bool("metricUnits", false)
        val value = "%.1f".format(java.util.Locale.US, prefs.getFloat("sailingSpeedTargetKnots", 5f) * (if (metric) 1.852f else 1f))
        val target = "目標速度：$value ${if (metric) "km/h" else "knot"}"
        val help = "設定速度より遅いと黄色、速いと緑、表示値（小数1桁）が同じ場合は白で表示します。色分けをOFFにすると従来どおり緑で表示します。"
        menuSections("セーリング", listOf("速度の色分け" to listOf(
            switchRow("速度しきい値の色分け", speedColoring) {
                prefs.edit().putBoolean("sailingSpeedHighlightEnabled", it).apply()
                refresh()
            },
            target to ::sailingSpeedInput,
            help to {}
        )), readOnly = setOf(help), enabled = mapOf(target to { bool("sailingSpeedHighlightEnabled", false) }), back = ::show, page = ::sailing)
    }
    private fun navigation() {
        val help = "目的地までの直線距離で計算します。平均速度は記録距離÷記録時間です。速度未取得・低速時は予想を表示しません。"
        menuSections("ナビゲーション", listOf("" to listOf(
            "予想時間の計算：${if (bool("arrivalUsesAverage", false)) "記録中の平均速度" else "現在の速度"}" to {
                booleanChoice("予想時間の計算", "arrivalUsesAverage", listOf("現在の速度", "記録中の平均速度"))
            },
            "時間の表示：${if (bool("showETA", false)) "到着時刻（ETA）" else "所要時間（ETE）"}" to {
                booleanChoice("時間の表示", "showETA", listOf("所要時間（ETE）", "到着時刻（ETA）"))
            },
            help to {}
        )), readOnly = setOf(help), back = ::show, page = ::navigation)
    }
    private fun map() {
        val style = when (prefs.getString("mapStyle", OpenFreeMapConfig.DEFAULT_STYLE)) {
            "bright" -> "明るい"; "positron" -> "薄い"; "dark" -> "暗い"; else -> "標準"
        }
        val mapProvider = "地図サービス：OpenFreeMap（OSM）"
        val offlineHelp = "OpenFreeMapを端末に保存すると、通信がない場所でも表示できます。保存範囲は地図画面で別に選びます。"
        menuSections("地図", listOf(
            "" to listOf(
                mapProvider to {},
                "地図の配色：$style" to { choice("OpenFreeMapの地図配色", "mapStyle", listOf("標準", "明るい", "薄い", "暗い"), listOf("liberty", "bright", "positron", "dark"), OpenFreeMapConfig.DEFAULT_STYLE) }
            ),
            "進路ライン" to listOf(
                toggle("進路ライン・距離目盛りを表示", "showCourse"),
                "進路ラインの長さ：${prefs.getInt("courseLineLengthMeters",500)}m" to { numberInput("進路ラインの長さ", "courseLineLengthMeters", 500, 100, 5000, "m") },
                "距離目盛りの間隔：${prefs.getInt("courseMarkIntervalMeters",100)}m" to { numberInput("距離目盛りの間隔", "courseMarkIntervalMeters", 100, 25, prefs.getInt("courseLineLengthMeters",500), "m") }
            ),
            "" to listOf(
                "一番下のコンパス表示：${if (prefs.getString("bottomCompassStyle", "coordinates")=="numericTape") "数値テープ" else "方位・座標"}" to {
                    choice("一番下のコンパス表示","bottomCompassStyle",listOf("方位・座標","数値テープ"),listOf("coordinates","numericTape"),"coordinates")
                },
                "オフライン地図を保存・管理" to { openOfflineMap() },
                offlineHelp to {}
            )
        ), readOnly = setOf(mapProvider, offlineHelp), back = ::show, page = ::map)
    }
    private fun zones() {
        val areas = library.features.filter { it.kind == "circle" || it.kind == "area" }
        val ids = prefs.getString("zoneSelected", "").orEmpty().split(",").filter { it.isNotBlank() }.toMutableSet()
        val emptyHelp = "地図ライブラリで円または多角形エリアを作成してください。線は対象外です。"
        val status = "通知の許可：${if (NotificationManagerCompat.from(activity).areNotificationsEnabled()) "許可済み" else "端末の設定を確認"}"
        val behavior = "画面表示中、またはGPS記録中に検知します。アプリ終了・記録停止中のバックグラウンドでは監視しません。最初の位置は基準として登録し、通知しません。"
        val gpsHelp = "GPS精度：設定した誤差以内の測位だけを判定に使います。"
        val marginHelp = "境界からの余裕：境界から、この距離またはGPS誤差の大きい方より離れるまで判定を保留します。"
        val countHelp = "連続確認回数：同じ側の測位が指定回数続いた時に通知します。"
        val monitored = if (areas.isEmpty()) listOf(emptyHelp to {}) else areas.map { area ->
            switchRow(area.name + if (area.group.isBlank()) "" else "（${area.group}）", area.id in ids) { checked ->
                if (checked) ids.add(area.id) else ids.remove(area.id)
                prefs.edit().putString("zoneSelected", ids.sorted().joinToString(",")).apply()
                refresh()
            }
        }
        menuSections("ゾーンアラート", listOf(
            "動作" to listOf(
                toggle("ゾーンアラートを有効にする", "zoneEnabled", false),
                behavior to {},
                toggle("エリアに入ったら通知", "zoneEnter"),
                toggle("エリアから出たら通知", "zoneExit"),
                toggle("通知音", "zoneSound"),
                toggle("画面表示中の触覚通知", "zoneHaptic"),
                status to {},
                "通知設定を確認" to {
                    activity.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName))
                }
            ),
            "監視するエリア" to monitored,
            "誤通知を抑える設定" to listOf(
                "使用するGPS精度：±${prefs.getInt("zoneAccuracy",50)}m" to { number("使用するGPS精度", "zoneAccuracy", listOf(20,50,100), 50, "m以内") },
                "境界からの余裕：${prefs.getInt("zoneMargin",10)}m" to { number("境界からの余裕", "zoneMargin", listOf(5,10,20), 10, "m") },
                "連続確認回数：${prefs.getInt("zoneConfirmations",3)}回" to { number("連続確認回数", "zoneConfirmations", listOf(2,3,5), 3, "回") },
                gpsHelp to {}, marginHelp to {}, countHelp to {}
            )
        ), readOnly = setOf(emptyHelp, behavior, status, gpsHelp, marginHelp, countHelp), back = ::show, page = ::zones)
    }
}
