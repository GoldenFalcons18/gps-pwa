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
    private fun menu(title:String,items:List<Pair<String,()->Unit>>) = menuSections(title,listOf("" to items))
    private fun menuSections(
        title: String,
        sections: List<Pair<String, List<Pair<String, () -> Unit>>>>,
        readOnly: Set<String> = emptySet(),
        headingSwitch: Boolean = false
    ) {
        val sheet=com.google.android.material.bottomsheet.BottomSheetDialog(activity)
        val density=activity.resources.displayMetrics.density
        val root=android.widget.LinearLayout(activity).apply {
            orientation=android.widget.LinearLayout.VERTICAL
            background = android.graphics.drawable.GradientDrawable().apply {
                setColor(0xff101012.toInt()); cornerRadius = 16 * density
            }
        }
        val header=android.widget.LinearLayout(activity).apply {
            orientation=android.widget.LinearLayout.HORIZONTAL
            gravity=android.view.Gravity.CENTER_VERTICAL
            setPadding((20*density).toInt(),(10*density).toInt(),(20*density).toInt(),(10*density).toInt())
        }
        header.addView(android.view.View(activity),android.widget.LinearLayout.LayoutParams(0,1,1f))
        header.addView(android.widget.TextView(activity).apply {
            text="完了";textSize=17f;setTextColor(android.graphics.Color.rgb(255,159,10))
            gravity=android.view.Gravity.CENTER
            setPadding((12*density).toInt(),(8*density).toInt(),(4*density).toInt(),(8*density).toInt())
            setOnClickListener { sheet.dismiss() }
        })
        root.addView(header)
        root.addView(android.widget.TextView(activity).apply {
            text=title; textSize=29f; setTextColor(android.graphics.Color.WHITE)
            setTypeface(null,android.graphics.Typeface.BOLD)
            setPadding((20*density).toInt(),0,(20*density).toInt(),(6*density).toInt())
        })
        val scroll=android.widget.ScrollView(activity)
        val content=android.widget.LinearLayout(activity).apply {
            orientation=android.widget.LinearLayout.VERTICAL
            setPadding((18*density).toInt(),(8*density).toInt(),(18*density).toInt(),(28*density).toInt())
        }
        sections.forEach { (sectionTitle,items) ->
            if(sectionTitle.isNotBlank()) content.addView(android.widget.TextView(activity).apply {
                text=sectionTitle;textSize=13f;setTextColor(android.graphics.Color.LTGRAY)
                setPadding((8*density).toInt(),(16*density).toInt(),(8*density).toInt(),(8*density).toInt())
            })
            val group=android.widget.LinearLayout(activity).apply {
                orientation=android.widget.LinearLayout.VERTICAL
                background=android.graphics.drawable.GradientDrawable().apply {
                    setColor(android.graphics.Color.rgb(28,28,30));cornerRadius=18*density
                }
                clipToOutline=true
            }
            items.forEachIndexed { index,item ->
                val row = if (headingSwitch && item.first == "端末の向きで追従") {
                    androidx.appcompat.widget.SwitchCompat(activity).apply {
                        text = item.first
                        textSize = 17f
                        setTextColor(android.graphics.Color.WHITE)
                        minHeight = (54*density).toInt()
                        setPadding((16*density).toInt(),(10*density).toInt(),(16*density).toInt(),(10*density).toInt())
                        isChecked = !bool("preferGpsHeading", false)
                        setOnCheckedChangeListener { _, checked ->
                            prefs.edit().putBoolean("preferGpsHeading", !checked).apply()
                            refresh()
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
                        addView(android.widget.TextView(activity).apply {
                            text=if(labelAndValue.size==2) labelAndValue[1]+"  ⌄" else "›"
                            textSize=if(labelAndValue.size==2) 14f else 20f
                            setTextColor(if(labelAndValue.size==2) 0xffff9f0a.toInt() else 0xff8e8e93.toInt())
                            maxWidth=(155*density).toInt()
                            gravity=android.view.Gravity.END
                        },android.widget.LinearLayout.LayoutParams(-2,-2))
                        contentDescription=item.first.trim()
                        isFocusable=true;setOnClickListener { sheet.dismiss();item.second() }
                    }
                } else android.widget.TextView(activity).apply {
                    text=item.first;textSize=13f;setTextColor(android.graphics.Color.LTGRAY)
                    setPadding((16*density).toInt(),(8*density).toInt(),(16*density).toInt(),(10*density).toInt())
                }
                group.addView(row,android.widget.LinearLayout.LayoutParams(-1,-2))
                if(index<items.lastIndex) group.addView(android.view.View(activity).apply { setBackgroundColor(android.graphics.Color.rgb(58,58,60)) },
                    android.widget.LinearLayout.LayoutParams(-1,(1*density).toInt()).apply { leftMargin=(16*density).toInt();rightMargin=(16*density).toInt() })
            }
            content.addView(group)
        }
        scroll.addView(content)
        root.addView(scroll,android.widget.LinearLayout.LayoutParams(-1,0,1f))
        sheet.setContentView(root)
        sheet.show()
        sheet.behavior.state=com.google.android.material.bottomsheet.BottomSheetBehavior.STATE_EXPANDED
        sheet.behavior.skipCollapsed=true
        sheet.window?.setLayout(-1,-1)
        sheet.window?.statusBarColor=android.graphics.Color.BLACK
        sheet.window?.navigationBarColor=android.graphics.Color.BLACK
        sheet.window?.decorView?.let { decor ->
            androidx.core.view.WindowInsetsControllerCompat(sheet.window!!,decor).isAppearanceLightStatusBars=false
        }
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
    private fun toggle(label:String,key:String,default:Boolean=true):Pair<String,()->Unit> =
        "$label：${if(bool(key,default)) "ON" else "OFF"}" to { switchDialog(label,key,default) }

    private fun switchDialog(label:String,key:String,default:Boolean) {
        val sheet=com.google.android.material.bottomsheet.BottomSheetDialog(activity)
        val column=android.widget.LinearLayout(activity).apply {
            orientation=android.widget.LinearLayout.VERTICAL
            setPadding(20,18,20,18)
            setBackgroundColor(android.graphics.Color.rgb(22,22,22))
        }
        column.addView(android.widget.TextView(activity).apply {
            text=label
            textSize=20f
            setTextColor(android.graphics.Color.WHITE)
            setTypeface(null,android.graphics.Typeface.BOLD)
            setPadding(0,0,0,12)
        })
        val row=android.widget.LinearLayout(activity).apply {
            orientation=android.widget.LinearLayout.HORIZONTAL
            gravity=android.view.Gravity.CENTER_VERTICAL
            setPadding(0,8,0,8)
        }
        row.addView(android.widget.TextView(activity).apply {
            text="無効                         有効"
            textSize=15f
            setTextColor(android.graphics.Color.LTGRAY)
            layoutParams=android.widget.LinearLayout.LayoutParams(0,-2,1f)
        })
        val control=com.google.android.material.switchmaterial.SwitchMaterial(activity).apply {
            isChecked=bool(key,default)
            contentDescription=label
            setOnCheckedChangeListener { _,value ->
                prefs.edit().putBoolean(key,value).apply()
                if(key=="zoneEnabled" && value && Build.VERSION.SDK_INT>=33)
                    ActivityCompat.requestPermissions(activity,arrayOf(Manifest.permission.POST_NOTIFICATIONS),11)
                refresh()
            }
        }
        row.addView(control)
        column.addView(row)
        column.addView(android.widget.Button(activity).apply {
            text="完了"
            setOnClickListener { sheet.dismiss() }
        })
        sheet.setContentView(column)
        sheet.show()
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
        AlertDialog.Builder(activity).setTitle(title)
            .setMessage("値を数値で入力してください（$min〜$max$unit）")
            .setView(input)
            .setNegativeButton("キャンセル",null)
            .setPositiveButton("保存") { _, _ ->
                val value=input.text.toString().toIntOrNull()
                if(value==null) android.widget.Toast.makeText(activity,"数値を入力してください",android.widget.Toast.LENGTH_SHORT).show()
                else { prefs.edit().putInt(key,value.coerceIn(min,max)).apply();refresh() }
            }.show()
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
        val version = "Sailing GPS ${BuildConfig.VERSION_NAME} · build ${BuildConfig.VERSION_CODE}"
        val gpsReadout = gpsStatus.ifBlank { "GPS精度 —" }
        val headingHelp = "OFFではGPS進行方位で追従します"
        menuSections("設定", listOf(
        "表示" to listOf(
            "単位：${if(bool("metricUnits",false)) "km/h / m・km" else "knot / nm"}" to { booleanChoice("単位","metricUnits",listOf("knot / nm","km/h / m・km")) },
            "モード：${listOf("スピードメーター","ナビゲーション","セーリング","タイマー","シグナル","風・マーク記録").getOrElse(prefs.getInt("displayMode",0)) { "スピードメーター" }} " to {
                val labels=listOf("スピードメーター","ナビゲーション","セーリング","タイマー","シグナル","風・マーク記録")
                menu("モード選択",labels.mapIndexed { index,label ->
                    (if(prefs.getInt("displayMode",0)==index) "✓  " else "    ")+label to { onModeSelected(index);refresh() }
                })
            },
            "端末の向きで追従" to {},
            headingHelp to {},
            "計器の方位：${if(bool("instrumentMagnetic",false)) "磁気コンパス・磁北" else "GPS進路・真北"}" to {
                booleanChoice("計器の方位","instrumentMagnetic",listOf("GPS進路・真北","磁気コンパス・磁北"))
            },
            "コンパス中央の表示：${if(prefs.getString("compassCenterMode","absolute")=="relative") "相対方位" else "絶対方位"}" to { choice("コンパス中央の表示","compassCenterMode",listOf("絶対方位","相対方位（左右）"),listOf("absolute","relative"),"absolute") },
            "下部コンパス表示：${if(prefs.getString("bottomCompassStyle","coordinates")=="numericTape") "数値テープ" else "方位・座標"}" to { choice("下部コンパス表示","bottomCompassStyle",listOf("方位・座標","数値テープ"),listOf("coordinates","numericTape"),"coordinates") }
        ),
        "詳細設定" to listOf(
            "速度・座標・時刻" to ::display,"セーリング" to ::sailing,"ナビゲーション" to ::navigation,"地図" to ::map,"ゾーンアラート" to ::zones
        ),
        "ウェイポイント" to listOf(
            "デフォルトの保存先：$currentFolder" to { choice("デフォルトの保存先","mainWaypointFolder",folders,folders,currentFolder) }
        ),
        "GPS" to listOf(gpsReadout to {}),
        "アプリ" to listOf(version to {})
        ), readOnly = setOf(gpsReadout, version, headingHelp), headingSwitch = true)
    }

    private fun display():Unit=menu("速度・単位・座標・時刻",listOf(
        "単位：${if(bool("metricUnits",false)) "km/h・m/km" else "knot・nm"}" to {
            booleanChoice("単位","metricUnits",listOf("knot・nm","km/h・m/km"))
        },
        toggle("小数点を大きく表示","largeDecimal"),
        "ゼロ速度の表示補正" to {choice("速度表示だけを補正（記録値は保持）","zeroSpeedThreshold",listOf("補正なし","0.5 knot未満をゼロ","1.0 knot未満をゼロ"),listOf("0","0.5","1.0"),"0")},
        "座標の表示形式" to {choice("座標の表示形式","coordinateFormat",listOf("度分（35°19.0000′N）","度（35.316667°N）","度分秒（35°19′00.0″N）"),listOf("dm","dd","dms"),"dm")},
        toggle("12時間表示","twelveHourClock",false),toggle("画面を自動ロックしない","keepScreenAwake",false)))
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
            }.show()
    }
    private fun sailing():Unit=menu("セーリング",listOf(
        toggle("速度しきい値の色分け","sailingSpeedHighlightEnabled",false),
        ("目標速度："+ "%.1f".format(java.util.Locale.US,prefs.getFloat("sailingSpeedTargetKnots",5f)*(if(bool("metricUnits",false)) 1.852f else 1f))+" "+if(bool("metricUnits",false)) "km/h" else "knot") to ::sailingSpeedInput,
        "表示色：遅いと黄色・速いと緑・同じなら白" to { message("速度表示の色","表示値（小数1桁）で比べます。色分けをOFFにすると速度は従来どおり緑です。") }))
    private fun navigation():Unit=menu("ナビゲーション",listOf(
        "地図の追従方位：${if(bool("preferGpsHeading",false)) "GPS進路" else "磁気コンパス"}" to {
            booleanChoice("地図の追従方位","preferGpsHeading",listOf("磁気コンパス","GPS進路"))
        },
        "計器の北基準：${if(bool("instrumentMagnetic",false)) "磁北" else "真北"}" to {
            booleanChoice("計器の北基準","instrumentMagnetic",listOf("真北","磁北"))
        },
        "コンパス中央の表示：${if(prefs.getString("compassCenterMode","absolute")=="relative") "相対方位" else "絶対方位"}" to {
            choice("コンパス中央の表示","compassCenterMode",listOf("絶対方位","相対方位（左右）"),listOf("absolute","relative"),"absolute")
        },
        "平均速度：${if(bool("arrivalUsesAverage",false)) "使用する" else "使用しない"}" to {
            booleanChoice("予想時間の速度","arrivalUsesAverage",listOf("現在の速度","記録中の平均速度"))
        },
        "時間表示：${if(bool("showETA",false)) "到着時刻（ETA）" else "所要時間（ETE）"}" to {
            booleanChoice("時間表示","showETA",listOf("所要時間（ETE）","到着時刻（ETA）"))
        },
        "方位について" to {message("方位について","地図の追従方位と計器の北基準は別々に設定できます。計器は航行中にGPS進路を使い、磁北を選ぶと偏角を補正します。停止中やGPS進路が不安定なときは磁気コンパスに切り替えます。")},
        "予想時間について" to {message("予想時間について","目標までの直線距離を、選択した速度で割って計算します。未取得・低速時は予想を表示しません。")}))
    private fun map():Unit=menu("地図",listOf(
        "地図の配色：${when(prefs.getString("mapStyle",OpenFreeMapConfig.DEFAULT_STYLE)) {"bright"->"明るい";"positron"->"薄い";"dark"->"暗い";else->"標準"}} " to {
            choice("OpenFreeMapの地図配色","mapStyle",listOf("標準","明るい","薄い","暗い"),listOf("liberty","bright","positron","dark"),OpenFreeMapConfig.DEFAULT_STYLE)
        },
        "進路ライン・距離目盛り：${if(bool("showCourse")) "ON" else "OFF"}" to {prefs.edit().putBoolean("showCourse",!bool("showCourse")).apply();refresh();map()},
        "進路ラインの長さ：${prefs.getInt("courseLineLengthMeters",500)}m" to {numberInput("進路ラインの長さ","courseLineLengthMeters",500,100,5000,"m")},
        "距離目盛りの間隔：${prefs.getInt("courseMarkIntervalMeters",100)}m" to {numberInput("距離目盛りの間隔","courseMarkIntervalMeters",100,25,prefs.getInt("courseLineLengthMeters",500),"m")},
        "オフライン地図を保存・管理" to {openOfflineMap()},
        "オフライン地図について" to {message("オフライン地図について","地図範囲の選択と最大ズームの確認は専用画面で行います。範囲を選んで保存した地図は端末内に保存され、同じ画面から一時停止・再開・削除できます。")},
        "縮尺・地点表示について" to {message("地図について","地図の＋／−で航行中も縮尺を変更できます。地点名とマークは目標地点も同じ大きさです。地図データ：OpenFreeMap（© OpenStreetMap contributors）")}))
    private fun zones():Unit=menu("ゾーンアラート",listOf(
        toggle("有効","zoneEnabled",false),"監視するエリアを選択" to ::selectZones,
        toggle("エリアに入ったら通知","zoneEnter"),toggle("エリアから出たら通知","zoneExit"),toggle("通知音","zoneSound"),toggle("振動","zoneHaptic"),
        "使用するGPS精度：±${prefs.getInt("zoneAccuracy",50)}m" to {number("使用するGPS精度","zoneAccuracy",listOf(20,50,100),50,"m以内")},
        "境界からの余裕：${prefs.getInt("zoneMargin",10)}m" to {number("境界からの余裕","zoneMargin",listOf(5,10,20),10,"m")},
        "連続確認回数：${prefs.getInt("zoneConfirmations",3)}回" to {number("連続確認回数","zoneConfirmations",listOf(2,3,5),3,"回")},
        "端末の通知：${if(NotificationManagerCompat.from(activity).areNotificationsEnabled()) "許可済み" else "許可が必要"}" to {
            activity.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE,activity.packageName))
        },
        "各設定の意味" to {message("誤通知を抑える設定","GPS精度：指定した誤差以内の測位だけを判定に使います。境界からの余裕：境界から「GPS誤差」と「設定距離」の大きい方より離れるまで判定を保留します。連続確認回数：同じ側の新しい測位が指定回数続いた時に通知します。値を大きくすると誤通知を抑えやすくなりますが、通知は遅くなります。")},
        "動作条件について" to {message("動作条件について","画面表示中、またはGPS記録中に検知します。アプリ終了・記録停止中のバックグラウンドでは監視しません。\n最初の位置は基準として登録し、通知しません。\n境界からGPS誤差と余裕の大きい方以上に離れ、指定回数連続した位置で確定します。小さい円では十分な精度が必要です。\n音と振動は端末の通知設定にも従います.")}))
    private fun selectZones() {
        val areas=library.features.filter{it.kind in listOf("circle","area")}
        if(areas.isEmpty()) {message("監視するエリア","地図ライブラリで円または多角形エリアを作成してください。線は対象外です。");return}
        val ids=(prefs.getString("zoneSelected","") ?: "").split(",").filter{it.isNotBlank()}.toMutableSet()
        val sheet=com.google.android.material.bottomsheet.BottomSheetDialog(activity)
        val density=activity.resources.displayMetrics.density
        val column=android.widget.LinearLayout(activity).apply {
            orientation=android.widget.LinearLayout.VERTICAL
            setPadding((18*density).toInt(),(16*density).toInt(),(18*density).toInt(),(16*density).toInt())
            setBackgroundColor(android.graphics.Color.rgb(15,15,15))
        }
        column.addView(android.widget.TextView(activity).apply {
            text="監視するエリア";textSize=22f;setTextColor(android.graphics.Color.WHITE)
            setTypeface(null,android.graphics.Typeface.BOLD);setPadding(0,0,0,(10*density).toInt())
        })
        areas.forEach { area ->
            column.addView(android.widget.CheckBox(activity).apply {
                text=area.name+if(area.group.isBlank()) "" else "（${area.group}）"
                textSize=17f;setTextColor(android.graphics.Color.WHITE);isChecked=area.id in ids
                minHeight=(52*density).toInt()
                setOnCheckedChangeListener { _,checked -> if(checked) ids.add(area.id) else ids.remove(area.id) }
            })
        }
        val buttons=android.widget.LinearLayout(activity).apply { orientation=android.widget.LinearLayout.HORIZONTAL }
        buttons.addView(android.widget.Button(activity).apply { text="キャンセル";isAllCaps=false;setOnClickListener { sheet.dismiss() } },
            android.widget.LinearLayout.LayoutParams(0,-2,1f))
        buttons.addView(android.widget.Button(activity).apply {
            text="保存";isAllCaps=false;setOnClickListener {
                prefs.edit().putString("zoneSelected",ids.sorted().joinToString(",")).apply()
                refresh();sheet.dismiss()
            }
        },android.widget.LinearLayout.LayoutParams(0,-2,1f))
        column.addView(buttons)
        sheet.setContentView(android.widget.ScrollView(activity).apply { addView(column) })
        sheet.show()
        sheet.behavior.state=com.google.android.material.bottomsheet.BottomSheetBehavior.STATE_EXPANDED
    }
}
