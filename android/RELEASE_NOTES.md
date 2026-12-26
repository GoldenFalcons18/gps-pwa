# 1.9.16

- 地図の全画面切替ボタンを小型化し、押しやすさを維持しました。
- Android versionCode 141.

# 1.9.15

- 地図を全画面表示・通常表示に切り替えられるようにしました。
- ウェイポイントの座標をキーボードで直接入力でき、座標形式切替と度分の小数4桁入力に対応しました。
- Android versionCode 140.

# 1.9.14

- ウェイポイント名を複数行で入力・保存できるようにしました。
- 地図の名称表示も改行に対応し、既存のウェイポイントの座標・IDは変更しません。
- Android versionCode 139.

# 1.9.13

- iPhoneを基準に、Androidのメニュー・設定・地図操作・記録などの画面と操作を調整しました。
- スタートラインをリセットすると両端の位置を消し、保存済みのウェイポイントは残します。
- 風・マークの記録は日別削除・全削除に対応したままです。GPS航跡は削除されません。
- Android versionCode 138; iPhone / Watch build 152.

# 1.9.12

- 風とマークの記録を日付ごとに管理できるようになりました。
- 選択日のみの削除と全削除に対応。どちらも確認が必要で、保存したGPS航跡は残ります。
- Android versionCode 137; iPhone / Watch build 151.

# 1.9.11

- 風CSVの保存名を正しいテンプレート名 wind-log.csv に修正。
- Android versionCode 136; iPhone / Watch build 149.

# 1.9.10

- 風・マーク記録をCSVテンプレートに合わせ、マークはdate/time/tag/座標、風はtime/位置/風向/風速の列で保存します。
- 以前に保存したA点・B点の記録も読み込み、A・Bのマークとして新しいCSVへ変換します。
- Android versionCode 135; iPhone / Watch build 147.

# 1.9.9

- Android and iPhone navigation panels now match in responsive sizing and in ETA, pace, target bearing, SOG, and time presentation.
- Keep compass tape heading numbers synchronized with the animated marks while the device turns.
- Android versionCode 134; iPhone / Watch build 146.

# 1.9.7

- Android navigation values now shrink to fit narrow screens instead of wrapping or clipping. Current coordinates remain visible in two lines, matching iPhone.
- Android versionCode 132.

# 1.9.6

- 「0秒合わせ」は実時間ではなく、カウントダウンの残り時間を最も近い「分:00」に合わせます。
- 下部コンパステープに中間目盛り（10度ごと）の数値を追加。
- Android versionCode 131、iPhone／Watch build 144。

# 1.9.5

- タイマーは選択時間からカウントし、実行中に0秒合わせができます。
- 更新通知から、アプリを離れずにAPKをダウンロードできます。
- セーリング画面の目標距離見出しと方位表示を調整しました。

# 1.9.4
- Androidの風・マーク記録モードを安定して開けるようにし、画面起動チェックを追加。
- Androidの地図でウェイポイントと名称を正しく再描画。
- Android/iPhoneの方位フレームと相対方位表示を調整し、セーリング画面の目標表示を読みやすく変更。
- Androidの設定から表示モードを選択できるようにし、iPhone版の設定構成に近づけました。
- Android versionCode 129、iPhone／Watch build 141。

# 1.9.3
- セーリングモードの目標方位に絶対方位を主表示し、相対角度と30分刻みの時刻方向を追加。
- モード名タップでは標準4モードを巡回し、シグナルと風・マーク記録はモード選択から開くよう統一。
- Androidの目標方位にも相対角度・時刻方向を表示し、上部のシグナル直行ボタンをモード選択へ集約。
- Android versionCode 128、iPhone／Watch build 140。

# 1.9.2
- Androidで最後に受信した現在地を1時間保持し、GPS再取得中やアプリ再起動後も地図に表示。古い速度・方位は使わず、受信状態は赤で示します。
- 風向・風速を現在地と時刻とともに記録し、テンプレート形式の風CSVとして保存できるモードを追加。
- GPSからA点・B点のマーク位置を記録し、マークCSVとして保存できるように変更。
- Android versionCode 127。

# 1.9.0
- Androidで直近5分以内の最終測位を地図に表示し、GPS再取得中も現在地マーカーが消えないよう修正。キャッシュ位置は赤い受信状態で示し、古い速度は表示しません。
- Android versionCode 125。

# 1.8.99
- 下部コンパステープを方位目盛り付きにし、左右の移動をアニメーション化。
- Androidの目標コンパスを拡大し、iPhoneに近いサイズへ調整。
- AndroidでGPS精度が低い時の誤った速度表示を抑制し、現在地マーカーが地図ラベルに隠れないよう修正。
- iPhoneの進路ラインと距離目盛りの数値入力を確定式に変更し、入力値を地図へ反映。
- Android versionCode 124、iPhone／Watch build 137。

# 1.8.98
- セーリングモードで目標速度を設定し、表示速度に応じて黄色・白・緑で色分けできる設定を追加（初期設定OFF）。
- 画面の高さに合わせてセーリングの速度・方位表示を広げるよう調整。
- Android versionCode 123、iPhone／Watch build 135。

# 1.8.97
- Androidは回転ベクトルセンサーを優先して端末を傾けた際のコンパス方位の揺れを抑制。磁気コンパスが選択中に利用できない場合、GPS進路へ黙って切り替えず利用不可を表示。
- iPhoneも磁気方位の鮮度とセンサー精度を確認し、磁気コンパスが利用できない状態を表示。
- 進路ラインの長さ・距離目盛り間隔を数値入力に変更し、下部の方位・座標表示と数値コンパステープを切替可能に。
- Androidの目標カードのコンパス表示幅をiPhone版に合わせて調整。
- Android versionCode 122、iPhone／Watch build 133。

# 1.8.96
- オフライン地図の最小・最大ズームのプレビューを拡大し、選択した保存範囲をオレンジ枠で重ねて表示。表示範囲と保存範囲を見比べやすくしました。
- Android versionCode 121、iPhone／Watch build 132。

# 1.8.95
- オフライン地図の保存設定で、保存範囲と最小・最大ズーム時の表示を切り替えて確認できます。保存操作は設定に集約しました。
- Androidの地図操作ボタンを小さくし、地図表示領域を広げました。
- Androidの中央コンパスもiPhoneと同様に、方位に合わせて目盛りが回転します。
- Android versionCode 120、iPhone／Watch build 131。

# 1.8.94
- 地図上にウェイポイント名を表示し、タップで目標が切り替わらないよう修正。
- 地点の移動先には実在するグループだけを表示。グループがない場合は作成案内を表示。
- Android versionCode 119、iPhone／Watch build 130。

# 1.8.93
- AndroidとiPhoneの設定からオフライン地図の保存を開始でき、保存する範囲と最大ズームの見え方を分けて確認できます。
- 進路ラインと距離目盛りの長さ・間隔を設定でき、AppleマップとOpenFreeMapで同じ形状と表示に揃えました。
- Android versionCode 118、iPhone／Watch build 128。

# 1.8.92
- AndroidとiPhoneの地図ズームを同期し、ボタン操作・ピンチ操作・方位追従で倍率がずれないよう調整。
- オフライン地図の保存範囲を地図上の枠で選べるようにし、座標・ズーム・タイル数を表示。
- ウェイポイントの重なりを抑え、非表示グループと地図記号の表示を修正。
- Android versionCode 117、iPhone／Watch build 127。

# 1.8.91
- Androidのセーリング画面で目標値を枠内に調整。Androidのシグナル欄に固定行高を確保し、ホーン調整をiPhone版と同様に折りたたみ可能に変更し、開始時刻表示を日本語で統一。
- Android versionCode 116。

# 1.8.90
- Androidの地図追従時、現在地を画面中央に保ったまま端末方位に合わせて地図を回転。端末を回しても表示地点が現在地からずれないよう修正。
- GPS状態表示の文字崩れを修正。
- Android versionCode 115。

# 1.8.86
- Android地図をOpenFreeMapに切り替え、APIキー・課金なしで地図の配色変更と端末内オフライン保存に対応。
- オフライン地図はサービス条件に合わせて1回3,000タイル／50MB以内、最大4並列で保存。
- Android versionCode 111。

# 1.8.85
- コンパス中央は絶対方位を初期表示にし、設定で左右の相対方位へ切り替え可能に。
- Android versionCode 110。

# 1.8.84
- Androidのナビ画面をiPhoneの画面比率に合わせ、地図と計器欄を広げ、方位・現在地欄を適切な高さに調整。
- Android versionCode 109。

# 1.8.81
- Androidのナビゲーション画面をiPhoneに合わせてコンパクト化し、地図・目標・計器をスクロールせず見やすく配置。
- 初期表示から不要なモード切替列を隠し、画面内に表示する情報量を調整。
- Android versionCode 106。

# 1.8.80
- Androidの設定画面をiPhoneに近い暗色の選択シートへ統一し、地図追従方位と計器の磁北／真北を個別に設定可能に。
- ナビゲーション中も磁北を選べるようGPS進路を偏角補正し、低速時は磁気コンパスへ切替。
- ウェイポイント一覧に編集ボタンを追加し、ナビからの新規作成も専用画面に統一。
- ナビの距離・方位・目標名・ETE文字サイズをiPhoneに合わせて調整。
- Android versionCode 105。

# 1.8.79
- Androidの目標カードと記録サマリーをiPhoneの配置・文字サイズに合わせ、GPS進路表示と相対方位を追加。地図の全ウェイポイント表示操作を削除。
- iPhoneにも相対方位（何時方向）と計器用の磁気方位選択を追加。地図のGPS進路追従とは個別に選択できます。
- Android versionCode 104、iPhone／Watch build 116。

# 1.8.78
- Androidのモード別配置、記録状態に応じた操作、二列メニューをiPhone版に合わせて調整。カウンターのリセットでは保存済み航跡を保持。
- Android versionCode 103。

# 1.8.77
- 更新の自動確認を前回24時間から1時間間隔に短縮。Androidの最新安定リリースだけを確認して、更新案内の遅延を抑制。
- 更新案内はアプリが前面に戻ったときに表示する方式を明記。Android versionCode 102。

# 1.8.76
- Androidの操作画面を調整し、モード名から切替できるよう変更。画面幅に応じた目標情報と操作ボタンの表示、暗色設定ダイアログを適用。
- Android versionCode 101。

# 1.8.72
- 大きなカウントダウンを次の旗操作までの残り時間に統一し、クラス旗の降下／スタート時刻を別表示。
- AP降下、リコール操作、次の信号のアナウンスとWatch同期を修正。
- セーリング画面に目標距離を追加し、記録操作とモード切替を改善。
- Android versionCode 97、iPhone／Watch build 116。

# 1.8.71
- 大きなカウントダウンを次の旗操作までの残り時間に統一し、クラス旗の降下／スタート時刻を別表示。
- AP降下、リコール操作、次の信号のアナウンスとWatch同期を修正。
- セーリング画面に目標距離を追加し、記録操作とモード切替を改善。
- Android versionCode 96、iPhone／Watch build 115。

# 1.8.69
- AP降下後の再予告で、橙旗の「掲揚中」状態行を降下イベントと誤認し、橙旗を消してクラス旗と同時に上げ直す問題を修正。橙旗の手動状態は実際の降下イベントまで保持します。
- Android versionCode 94、iPhone／Watch build 113。

## 1.8.65
- AP表示中も、掲揚済みのオレンジ旗を別の柱に保持して表示。
- AP降下後も、設定された橙旗の待機時間と既存の掲揚動作を維持。
- 信号時刻の基準をntp.nict.jp同期に統一し、「0秒合わせ」はボタンを押した瞬間に開始。
- Android versionCode 90。

## 1.8.64
- iPhoneとApple Watchのバージョンを揃え、TestFlight配布パッケージを修正。
- Androidのバージョンを1.8.64（versionCode 89）に更新。
