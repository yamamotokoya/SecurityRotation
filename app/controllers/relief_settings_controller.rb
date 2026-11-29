# 休憩回しの範囲(Site#shared_relief)の切り替え。配置の画面の［全体で回す｜ローテーションごと］(rotations/_relief_mode_switch)から送る。
#   全体で回す(標準)   … 余った人(休憩回し)が、交代ありの配置も含めて現場のどこの休憩にも入る
#   ローテーションごと … 余った人をローテーションごと・交代ありの配置ごとに付け、その中で休む
# 現場のきまりなので、次に作る配置・時間割から使う(作った時間割は変えない)。計算の決まりは SharedReliefScheduler の先頭。
# 範囲が変わると休憩回しの欄の分け方が変わるので、編集中の日に手動で休憩回しの欄へ入れた振り分け(WorkDay#standby_groups)は消す
# (済んだ日は変えない)。前の「休憩回しの登録」の画面(設定▾の中)は 2026-11-28 に外し、配置の画面へまとめた。
# 押したあとは画面の一番上の知らせ(フラッシュ)を出さず、切り替えの所(#relief-mode)へ戻す。一番上まで戻ってから
# また下へスクロールし直す手間になるため(作り手の声 2026-11-28)。時間割を作ってある日は、配置の画面の
# 「時間割は前の配置のまま」の知らせ(WorkDay#schedule_outdated・#schedule-outdated)が出るので、その所へ戻す
# (切り替えの所へ戻すと、知らせが画面の外になって見えなかった)
class ReliefSettingsController < ApplicationController
  def update
    shared = params[:shared_relief] == "1"
    Current.site.update!(shared_relief: shared)
    schedule_exists = ScheduleSlot.where(work_date: Current.work_date).exists?
    work_day = WorkDay.find_by(date: Current.work_date)
    unless WorkDay.closed?(Current.work_date)
      # 時間割を作ってある日は、時間割が前の範囲のままになったことを覚えておく(WorkDay の先頭)
      work_day&.update!(standby_groups: {}, schedule_outdated: work_day.schedule_outdated || schedule_exists)
    end

    # 知らせが出る日(配置があり、時間割が前のまま・済んでいない日)は知らせの所へ。ほかは切り替えの所へ
    outdated_note = work_day&.schedule_outdated && work_day.assignments.present? && schedule_exists && !WorkDay.closed?(Current.work_date)
    redirect_to rotation_path(anchor: outdated_note ? "schedule-outdated" : "relief-mode")
  end
end
