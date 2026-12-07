package com.goldenfalcons.sailinggps

import android.content.Context
import android.widget.*
import androidx.appcompat.app.AlertDialog

/** Library operations are separate from target selection and GPS recording. */
class MapLibraryDialog(private val context: Context, private val points: () -> List<Waypoint>,
    private val state: () -> MapLibrary, private val save: (List<Waypoint>, MapLibrary) -> Unit,
    private val export: (List<Waypoint>, List<MapFeature>, String) -> Unit, private val importFile: () -> Unit) {
    private fun menu(title: String, actions: List<Pair<String,()->Unit>>) { AlertDialog.Builder(context).setTitle(title).setItems(actions.map{it.first}.toTypedArray()){_,i->actions[i].second()}.setNegativeButton("閉じる",null).show() }
    private fun groups() = (state().groups+points().map{it.group}+state().features.map{it.group}).filter{it.isNotBlank()}.distinct().sorted()
    fun show() {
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
            setBackgroundColor(0xff101012.toInt())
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
            addView(button("閉じる") { dialog.dismiss() })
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
                    setColor(0xff1c1c1e.toInt()); cornerRadius = dp(12).toFloat()
                }
                setPadding(dp(6), dp(2), dp(6), dp(2))
                build()
            }, LinearLayout.LayoutParams(-1, -2))
        }
        fun LinearLayout.textButton(title: String, action: () -> Unit) {
            addView(button(title, action).apply { gravity = android.view.Gravity.CENTER_VERTICAL or android.view.Gravity.START },
                LinearLayout.LayoutParams(-1, -2))
        }
        fun LinearLayout.actions(vararg items: Pair<String, () -> Unit>) {
            addView(LinearLayout(context).apply {
                gravity = android.view.Gravity.CENTER_VERTICAL
                for ((title, action) in items) addView(button(title, action), LinearLayout.LayoutParams(0, -2, 1f))
            }, LinearLayout.LayoutParams(-1, -2))
        }
        var scope = "全件"
        var exportGroup = ""
        var destination = groups().firstOrNull().orEmpty()
        val selectedIds = mutableSetOf<String>()
        fun output(format: String) {
            val all = points()
            val picked = when (scope) {
                "グループ" -> all.filter { it.group == exportGroup }
                "選択した地点" -> all.filter { it.id in selectedIds }
                else -> all
            }
            val features = state().features.filter { feature ->
                when (scope) {
                    "グループ" -> feature.group == exportGroup
                    "選択した地点" -> feature.waypointIds.isNotEmpty() && selectedIds.containsAll(feature.waypointIds)
                    else -> true
                }
            }
            val included = if (format == "json") picked else {
                val vertices = features.flatMap { it.waypointIds }.toSet()
                (picked + all.filter { it.id in vertices }).distinctBy { it.id }
            }
            export(included, if (format == "json") emptyList() else features, format)
        }
        section("インポート") {
            textButton("KMZ / KML / JSONを取り込む") { dialog.dismiss(); importFile() }
            addView(label("コンパス55のKMZを選べます。既存の地点は残して追加します。", muted, 13f).apply {
                setPadding(dp(8), 0, dp(8), dp(10))
            })
        }
        section("エクスポート") {
            val scopeButton = button("対象：全件  ⌄") {}
            scopeButton.gravity = android.view.Gravity.START or android.view.Gravity.CENTER_VERTICAL
            scopeButton.setOnClickListener {
                val options = listOf("全件", "グループ", "選択した地点")
                menu("対象", options.map { option ->
                    option to {
                        val names = (listOf("") + groups()).distinct()
                        if (option != "グループ") { scope = option; scopeButton.text = "対象：$scope  ⌄" }
                        else menu("グループ", names.map { g ->
                            g.ifEmpty { "メインフォルダ" } to {
                                scope = option; exportGroup = g
                                scopeButton.text = "対象：${g.ifEmpty { "メインフォルダ" }}  ⌄"
                            }
                        })
                    }
                })
            }
            addView(scopeButton)
            actions("KMZ" to { output("kmz") }, "KML" to { output("kml") }, "JSON・地点のみ" to { output("json") })
        }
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
                        dialog.dismiss(); show()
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
                addView(button("⋯") { dialog.dismiss(); groupActions(g) }.apply { contentDescription = "$g の操作" })
            })
            val destinationButton = button("選択した地点の移動先：${destination.ifEmpty { "—" }}") {}
            destinationButton.setOnClickListener {
                menu("選択した地点の移動先", groups().map { g -> g to {
                    destination = g; destinationButton.text = "選択した地点の移動先：$g"
                } })
            }
            addView(destinationButton)
            textButton("選択した地点を移動") {
                if (destination.isNotEmpty() && selectedIds.isNotEmpty()) {
                    save(points().map { if (it.id in selectedIds) it.copy(group = destination) else it }, state())
                    dialog.dismiss(); show()
                }
            }
        }
        section("エリア・直線") {
            actions("円" to { dialog.dismiss(); editFeature(null, "circle") },
                "囲み" to { dialog.dismiss(); editFeature(null, "area") },
                "直線" to { dialog.dismiss(); editFeature(null, "line") })
            for (feature in state().features) addView(LinearLayout(context).apply {
                gravity = android.view.Gravity.CENTER_VERTICAL
                addView(button(feature.name) { dialog.dismiss(); editFeature(feature, feature.kind) },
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
                            dialog.dismiss(); show()
                        }.setNegativeButton("キャンセル", null).show()
                })
            })
        }
        section("地点を選択（出力・所属変更用）") {
            for (waypoint in points()) addView(androidx.appcompat.widget.AppCompatCheckBox(context).apply {
                text = "${waypoint.name}   ${waypoint.group}"; setTextColor(white); minHeight = dp(44)
                setOnCheckedChangeListener { _, checked ->
                    if (checked) selectedIds.add(waypoint.id) else selectedIds.remove(waypoint.id)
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
            setBackgroundDrawableResource(android.R.color.transparent)
            setLayout(-1, -1)
            statusBarColor = android.graphics.Color.BLACK
            navigationBarColor = android.graphics.Color.BLACK
            androidx.core.view.WindowInsetsControllerCompat(this, decorView).isAppearanceLightStatusBars = false
        }
    }
    private fun selected(title: String, source: List<Waypoint> = points(), done: (List<Waypoint>)->Unit) {
        val all=source;val order=mutableListOf<Int>()
        AlertDialog.Builder(context).setTitle(title + "（選択順に結ぶ）")
            .setMultiChoiceItems(all.map{"${it.name} [${it.group.ifEmpty{"メインフォルダ"}}]"}.toTypedArray(),BooleanArray(all.size)){_,i,checked->if(checked)order.add(i) else order.remove(i)}
            .setPositiveButton("選択完了"){_,_->done(order.map{all[it]})}.setNegativeButton("キャンセル",null).show()
    }
    private fun textInput(title: String, initial: String="", done:(String)->Unit) {
        val input=EditText(context).apply{setText(initial);setSingleLine(true)}
        val d=AlertDialog.Builder(context).setTitle(title).setView(input).setPositiveButton("保存",null).setNegativeButton("キャンセル",null).create()
        d.setOnShowListener { d.getButton(-1).setOnClickListener { val name=input.text.toString().trim();if(name.isBlank())input.error="入力してください" else {done(name);d.dismiss()} } };d.show()
    }
    private fun groupList(): Unit = menu("グループ",listOf("＋ 新規グループ" to { textInput("グループ名"){g->save(points(),state().copy(groups=(state().groups+g).distinct()));groupList()} },"地点の所属を変更" to { selected("移動する地点"){selected->
        val ids=selected.map{it.id}.toSet()
        val destinations=groups()
        if(destinations.isEmpty()) Toast.makeText(context,"移動先グループがありません。先にグループを作成してください。",Toast.LENGTH_LONG).show()
        else menu("移動先",destinations.map{g->g to {save(points().map{if(it.id in ids)it.copy(group=g) else it},state());groupList()}})
    } })+groups().map{g->"${if(g in state().hiddenGroups)"非表示" else "表示"} · $g (${points().count{it.group==g}})" to { groupActions(g) }})
    private fun groupActions(g: String): Unit =menu(g,listOf(
        "表示 / 非表示" to {val hidden=state().hiddenGroups.toMutableSet();if(!hidden.add(g))hidden.remove(g);save(points(),state().copy(hiddenGroups=hidden));groupList()},
        "名前を変更" to {textInput("グループ名",g){n->save(points().map{if(it.group==g)it.copy(group=n)else it},state().copy(groups=(groups().filter{it!=g}+n).distinct(),hiddenGroups=state().hiddenGroups.map{if(it==g)n else it}.toSet(),features=state().features.map{if(it.group==g)it.copy(group=n)else it}));groupList()}},
        "グループを削除（地点は未分類へ）" to {AlertDialog.Builder(context).setTitle("グループを削除しますか？").setMessage("地点と図形は残して未分類に移します。").setPositiveButton("削除"){_,_->save(points().map{if(it.group==g)it.copy(group="メインフォルダ")else it},state().copy(groups=groups().filter{it!=g},hiddenGroups=state().hiddenGroups-g,features=state().features.map{if(it.group==g)it.copy(group="メインフォルダ")else it}));groupList()}.setNegativeButton("キャンセル",null).show()}))
    private fun featureList(): Unit = menu("エリア・直線",state().features.map{f->"${if(f.visible)"表示" else "非表示"} · ${f.name}" to {menu(f.name,listOf(
        "編集" to {editFeature(f,f.kind)},"表示 / 非表示" to {save(points(),state().copy(features=state().features.map{if(it.id==f.id)it.copy(visible=!it.visible)else it}));featureList()},
        "削除" to {AlertDialog.Builder(context).setTitle("${f.name}を削除しますか？").setPositiveButton("削除"){_,_->save(points(),state().copy(features=state().features.filter{it.id!=f.id}));featureList()}.setNegativeButton("キャンセル",null).show()}))}})
    private fun editFeature(original: MapFeature?, kind: String) {
        val name=EditText(context).apply{hint="名前";setText(original?.name ?: if(kind=="circle")"円エリア" else if(kind=="area")"囲みエリア" else "直線")}
        val radius=EditText(context).apply{hint="半径";inputType=8194;setText((original?.radius ?: 200.0).toString())}
        val unit=Spinner(context);val units=listOf("m","km","nm");val factors=listOf(1.0,1000.0,1852.0);var radiusFactor=1.0
        unit.adapter=ArrayAdapter(context,android.R.layout.simple_spinner_dropdown_item,units)
        unit.onItemSelectedListener=object:android.widget.AdapterView.OnItemSelectedListener {
            override fun onNothingSelected(parent:android.widget.AdapterView<*>?) {}
            override fun onItemSelected(parent:android.widget.AdapterView<*>?,view:android.view.View?,position:Int,id:Long) { val meters=radius.text.toString().toDoubleOrNull()?.times(radiusFactor);radiusFactor=factors[position];if(meters!=null)radius.setText((meters/radiusFactor).toString()) }
        }
        val color=EditText(context).apply{hint="#RRGGBB";setText(original?.color ?: "#00AAFF")}
        val group=Spinner(context);val names=listOf("")+groups();group.adapter=ArrayAdapter(context,android.R.layout.simple_spinner_dropdown_item,names.map{it.ifEmpty{"メインフォルダ"}});group.setSelection(names.indexOf(original?.group ?: "").coerceAtLeast(0))
        var ids=original?.waypointIds ?: emptyList();val chosen=TextView(context)
        val folder=Spinner(context);val folders=groups();folder.adapter=ArrayAdapter(context,android.R.layout.simple_spinner_dropdown_item,folders)
        val preferred=context.getSharedPreferences("display",Context.MODE_PRIVATE).getString("mainWaypointFolder","") ?: ""
        folder.setSelection(folders.indexOf(preferred).coerceAtLeast(0))
        val preview=org.osmdroid.views.MapView(context).apply { setTileSource(org.osmdroid.tileprovider.tilesource.TileSourceFactory.MAPNIK);setMultiTouchControls(true);layoutParams=LinearLayout.LayoutParams(-1,(240*context.resources.displayMetrics.density).toInt());setOnTouchListener{v,e->v.parent?.requestDisallowInterceptTouchEvent(e.action!=android.view.MotionEvent.ACTION_UP && e.action!=android.view.MotionEvent.ACTION_CANCEL);false} }
        fun drawPreview() {
            preview.overlays.clear()
            val selectedPoints=points().filter{it.id in ids}
            val visible=selectedPoints.ifEmpty{points().filter{it.group==folders.getOrNull(folder.selectedItemPosition)}}
            val meters=((radius.text.toString().toDoubleOrNull() ?: 0.0)*radiusFactor).coerceIn(0.0,1000000.0)
            val draft=MapFeature(name="preview",kind=kind,waypointIds=ids,coordinates=if(ids.isEmpty())original?.coordinates ?: emptyList() else emptyList(),radius=meters)
            val boundary=draft.boundary(points()).map{org.osmdroid.util.GeoPoint(it.lat,it.lon)}
            if(boundary.size>=3 && kind!="line")preview.overlays.add(org.osmdroid.views.overlay.Polygon(preview).apply{setPoints(boundary);outlinePaint.color=android.graphics.Color.CYAN;fillPaint.color=0x4000AAFF;outlinePaint.strokeWidth=3f})
            else if(boundary.size>=2)preview.overlays.add(org.osmdroid.views.overlay.Polyline(preview).apply{setPoints(boundary);outlinePaint.color=android.graphics.Color.CYAN;outlinePaint.strokeWidth=3f})
            visible.forEach{w->preview.overlays.add(org.osmdroid.views.overlay.Marker(preview).apply{position=org.osmdroid.util.GeoPoint(w.lat,w.lon);title=w.name})}
            val bounds=(boundary+visible.map{org.osmdroid.util.GeoPoint(it.lat,it.lon)}).distinct()
            preview.post { if(bounds.size>1)preview.zoomToBoundingBox(org.osmdroid.util.BoundingBox.fromGeoPoints(bounds),false,28,17.0,null) else if(bounds.isNotEmpty()){preview.controller.setZoom(16.0);preview.controller.setCenter(bounds.first())};preview.invalidate() }
        }
        fun update(){chosen.text=if(ids.isEmpty())"地点未選択（編集時は元の座標を維持）" else ids.mapNotNull{id->points().firstOrNull{it.id==id}?.name}.joinToString(" → ");if(kind=="circle")points().firstOrNull{it.id==ids.firstOrNull()}?.let{name.setText(it.name)};drawPreview()};update()
        val container=LinearLayout(context).apply {
            orientation=LinearLayout.VERTICAL;setPadding(24,12,24,12)
            addView(name);if(kind=="circle"){addView(radius);addView(unit)};addView(color);addView(group);addView(TextView(context).apply{text="作成中の地図（保存前の仮表示） · © OpenStreetMap contributors"});addView(preview);addView(TextView(context).apply{text="地点のフォルダ"});addView(folder);addView(chosen)
            addView(Button(context).apply {
                text=if(kind=="circle")"中心の地点を選ぶ" else "結ぶ順に地点を選ぶ"
                setOnClickListener {
                    val visible=points().filter{it.group==folders.getOrNull(folder.selectedItemPosition)}
                    if(kind=="circle")AlertDialog.Builder(context).setTitle("中心の地点").setItems(visible.map{it.name}.toTypedArray()){_,i->ids=listOf(visible[i].id);update()}.show()
                    else { val working=ids.toMutableList();AlertDialog.Builder(context).setTitle("結ぶ順に地点を選択").setMultiChoiceItems(visible.map{it.name}.toTypedArray(),BooleanArray(visible.size){visible[it].id in ids}){_,i,checked->if(checked){if(visible[i].id !in working)working.add(visible[i].id)}else working.remove(visible[i].id)}.setPositiveButton("選択完了"){_,_->ids=working;update()}.setNegativeButton("キャンセル",null).show() }
                }
            })
        }
        folder.onItemSelectedListener=object:AdapterView.OnItemSelectedListener { override fun onNothingSelected(parent:AdapterView<*>?){};override fun onItemSelected(parent:AdapterView<*>?,view:android.view.View?,position:Int,id:Long){drawPreview()} }
        radius.addTextChangedListener(object:android.text.TextWatcher{override fun beforeTextChanged(s:CharSequence?,start:Int,count:Int,after:Int){};override fun onTextChanged(s:CharSequence?,start:Int,before:Int,count:Int){drawPreview()};override fun afterTextChanged(s:android.text.Editable?){} })
        val d=AlertDialog.Builder(context).setTitle("エリア・直線").setView(ScrollView(context).apply{addView(container)}).setPositiveButton("保存",null).setNegativeButton("キャンセル",null).create()
        d.setOnShowListener{d.getButton(-1).setOnClickListener{runCatching{
            require(kind!="circle" || (if(ids.isEmpty())original?.coordinates?.size ?: 0 else ids.size)==1){"円の中心は1地点を選んでください"}
            val f=MapFeature(id=original?.id ?: java.util.UUID.randomUUID().toString(),name=if(kind=="circle")points().firstOrNull{it.id==ids.firstOrNull()}?.name ?: name.text.toString().trim() else name.text.toString().trim(),kind=kind,waypointIds=ids,coordinates=if(ids.isEmpty())original?.coordinates ?: emptyList() else emptyList(),radius=radius.text.toString().toDouble()*radiusFactor,color=color.text.toString().uppercase(),group=names[group.selectedItemPosition],visible=original?.visible ?: true);f.validate()
            save(points(),state().copy(features=state().features.filter{it.id!=f.id}+f));d.dismiss()
        }.onFailure{Toast.makeText(context,it.message,Toast.LENGTH_LONG).show()}}};d.setOnDismissListener{preview.onPause();preview.onDetach()};d.show();preview.onResume();drawPreview()
    }
}
