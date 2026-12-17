# 設計書: 「勤務を分ける」（2026-12-11。まだ作っていない）

作り手の決め: 現場の始業〜終業が9時間を超えたら「人が入れ替わる勤務はありますか？（同じ人が通しで／勤務を分ける）」とガイド。
勤務は時刻で区切り、名前はアプリが時刻から付けて利用者が直せる（早番・遅番・夜勤・当務、3つなら早番・中番・遅番）。
勤務を分けた現場だけ、出勤登録が「休み｜早番｜遅番」の選ぶ形。今の現場は何も変わらない。

## 方針
勤務を「1日の中の小さな現場」として扱い、今の1日分の処理（自動配置・時間割・休憩の見込み）を勤務ごとにそのまま回す。
`Current.site_shift` を足し、RotationGroup・出勤（Staff.attending_on）・Post.active_on・WorkDay を勤務で絞る。計算の中身はほぼ変えない。

## データ（マイグレーション1つ。今の行には何も書かない）
- 新テーブル site_shifts（site_id, name〈6文字まで〉, auto_name, start_time, end_time, position）。勤務が2つ以上＝分けた現場（Site#split_shifts?）
- work_histories.site_shift_id（null可、on_delete nullify）… 1人1日1勤務
- rotation_groups.site_shift_id（null可）… ローテーションは利用者に選ばせず、勤務ごとの写しをアプリが作る（for_post!）。順番・交代の間隔は写しにそろえる。時刻は勤務の時刻
- work_days.site_shift_id（null可）… 名札の配置は勤務ごとの行。共有リンク・必要を決めた印・休憩回しの記録は日の行。一意索引を部分索引2つに作り直す
- 配置場所には列を足さない。必要な時間が空なら全勤務、あれば重なる勤務だけで使う

## 画面
- 出勤登録: 勤務ごとに「出勤◯人／必要◯人」、合計（無料は1日10人まで）。1人ずつ「休み｜早番｜遅番」。まとめて出勤は勤務を選んで。前の日と同じ人は勤務も写す（前の日が分ける前の人は出勤にせず「勤務を選んでください」）
- 現場の登録・会社の設定の現場の行: 9時間超でガイド。勤務の編集は別画面（SiteShiftsController）。Stimulus site_shifts_controller.js
- 配置の画面・時間割の画面: 勤務のタブ。共有リンクは1日1つで勤務ごとの見出し

## 計算
- DailyPlanBuilder を勤務ごとに繰り返す（上限は1日合計で先に1回）
- schedule_window: 勤務の写しは勤務の始業〜終業のまま（案Dの広げはしない）
- 休憩回しは勤務をまたがない。重なる時間（早番〜15:00・遅番14:00〜）は引き継ぎとして両方入る
- 夜勤の日付は始まった日（今の決まりのまま）

## 直す所の注意（WorkDay を日付だけで探している所）
shared_relief_scheduler.rb 191・194行、work_day.rb mark_posts_decided!、rotation_groups/board.html.erb 52・57行、share_links_controller、relief_settings_controller 16行

## 作業の順
1. rotation-logic: マイグレーション・モデル・絞り込み・DailyPlanBuilder・計算のテスト
2. release-prep: 本番のコピーでマイグレーションのお試し（work_days の重複0件）
3. ui-builder: 出勤登録・現場の登録/設定・勤務のタブ・共有リンク・Stimulus
4. qa-tester: 結合テスト・390px の画面

## 決めること（推奨）
1. ローテーションは選ばせず勤務ごとの写し 2. 勤務は最初の版4つまで 3. 1人1日1勤務 4. 無料の上限は勤務を合わせた人数
5. 共有リンクは1日1つ・勤務の見出し 6. 重なる時間は引き継ぎ・休憩回しは勤務をまたがない
7. 使用中の現場を分けたら今日以降の未済の時間割を消す（確認を出す） 8. 前の日が分ける前の人は出勤にしない
9. 勤務を変えられるのは会社の管理者だけ 10. 4つ目の昼の勤務は早番・中番1・中番2・遅番 11. 分けた現場ではローテーションの画面の時刻は勤務で決まる

## 作り手の決め（2026-12-11）
- 1・2・4〜8・10・11: 推奨どおり。ガイドの文は「始業から終業まで◯時間あります。勤務を分けますか？（例：日勤・夜勤、早番・遅番）( ) 分けない ( ) 分ける」。半分に分けたあと、時刻・名前・数は自由に変えられる
- 3: 同じ人が同じ日に2つの勤務に入ってよい（推奨の「許さない」から変更）。→ 出勤登録は勤務ごとに付ける形、work_histories は勤務ごとに1行、人数の上限・評価の日数は人で数える（distinct）。時間が重なる2つの勤務には同じ人を入れない（案）。長時間になるときは知らせる（案）
- 9: 勤務を変えられるのは、会社の管理者と現場の責任者（現場のリーダー）。会社がお金を出し、現場のリーダーが使うサービスだから

## 作業1（データと計算）の受け渡し（2026-12-11 rotation-logic）
- Current.site_shift = shift（勤務のタブ）。既定は SiteShift.current_for(site, now:)
- site.split_shifts? / site.shift_list / site.suggest_split? / site.hours_minutes / Site::SPLIT_GUIDE_MINUTES
- site.update(site_shifts_attributes: [...])（allow_destroy。名前を直したら auto_name: false。空で送ると自動）
- shift.name / hours_label / window / minutes、SiteShift::MAX（4）
- site.split_impact(from: Date.current) → { dates:, slots: }、site.clear_unsplit_schedules!、1つ以下になると site.unsplit! が自動
- staff.attend_on!(date, shift, on: true/false)（false なら staff.errors[:base]。重なる勤務・前後の日の夜勤も見る）
- Staff.attending_on(date, shift: Current.site_shift)（nil・:all は1日全体、distinct）、Staff.long_shift_hours_on(date)（13時間超）
- AttendanceLimit#attending_count / allows_adding?(n) / allows_staff?(staff)
- DailyPlanBuilder#call の result.shift_results（ShiftResult: shift, status, policy, balanced, shortage, missing, groups, failed_groups）。分けた現場では上の段の shortage は nil
- WorkDay.for(date)（今の勤務の行）/ WorkDay.day_row(date)（日の行: 共有リンク・必要を決めた印・休憩回しの記録）
- 画面側で day_row に直す所: rotation_groups/board.html.erb、share_links_controller、relief_settings_controller、OnboardingChecklist、DemoGuide
- 出勤を付ける所（StaffsController の toggle_attendance・attend・attend_previous、名簿の取り込み upsert_from_roster_row!）は分けた現場では attend_on! に
- 会社の設定から別の現場の勤務を編集するときは Current.set(site: その現場) { site.site_shifts }

## 2026-12-17 勤務ごとのローテーション設定（作り手の決定）
勤務ごとに「交代の間隔・ローテーション順・回る/必要な配置場所」が違う現場に対応する。設定の画面（ローテーション・配置場所）は勤務のタブを使わず、1画面に勤務ごとの欄を並べる。タブはその日の作業の画面（出勤・配置・時間割）だけで使う。
- 段階0: 今の不具合（タブを開いて作ると遅番が既定値になる／不要にした配置場所が1班だけの作り直しで戻る）を直す
- 段階1: slot_duration_minutes・rotation_sequence を SYNCED_COLUMNS から外し、勤務ごとに持つ。［早番と同じにする］
- 段階2: post_site_shifts（DB変更あり）。配置場所の「必要な勤務」
- 段階3: 画面（ui-builder）
決め事: 1 外した配置場所はその勤務では不要（案A） 2 足した勤務は最初の勤務の値で始める 3 分けるのをやめたら最初の勤務の設定を残す 4 交代ありの配置の間隔は勤務ごとにしない（要望が出たら） 5 ［早番と同じにする］は例外ルールも写す 6 必要な勤務を全部外す保存は止める
