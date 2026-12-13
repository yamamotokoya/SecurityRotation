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
  include ShiftScoped
  def update
    shared = params[:shared_relief] == "1"
    Current.site.update!(shared_relief: shared)
    # 時間割があるかは、その日の全部の勤務で見る(勤務を分けた現場で、今のタブの勤務に時間割が無くても、ほかの勤務にあれば印を付ける)
    schedule_exists = ScheduleSlot.unscoped.where(work_date: Current.work_date, rotation_group_id: RotationGroup.across_shifts.select(:id)).exists?
    # 勤務を分けた現場では、その日の全部の行(日の行と勤務ごとの行)に印を付ける(休憩回しの範囲は現場のきまり)
    rows = WorkDay.unscope(where: :site_shift_id).where(date: Current.work_date).to_a
    unless WorkDay.closed?(Current.work_date)
      # 時間割を作ってある日は、時間割が前の範囲のままになったことを覚えておく(WorkDay の先頭)
      rows.each { |row| row.update!(standby_groups: {}, schedule_outdated: row.schedule_outdated || schedule_exists) }
    end
    # 知らせは、配置の画面で見ている行(今の勤務の行。分けていない現場は日の行)で決める
    work_day = rows.find { |row| row.site_shift_id == Current.site_shift&.id }

    # 知らせが出る日(配置があり、時間割が前のまま・済んでいない日)は知らせの所へ。ほかは切り替えの所へ
    outdated_note = work_day&.schedule_outdated && work_day.assignments.present? && schedule_exists && !WorkDay.closed?(Current.work_date)
    redirect_to rotation_path(anchor: outdated_note ? "schedule-outdated" : "relief-mode")
  end
end
