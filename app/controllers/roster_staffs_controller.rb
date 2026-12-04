# 会社の名簿からスタッフを消す(会社の管理者だけ)。全現場の出勤・時間割からも外れる。
# 消す理由(Staff::ROSTER_REMOVAL_REASONS)を必ず選ぶ。退職なら出勤の記録は退職者として残り
# (WorkHistory の先頭)、間違えて登録した人なら出勤の記録も消える
class RosterStaffsController < ApplicationController
  include ScheduleChangeRecording
  before_action :require_admin
  # 編集中の日の時間割からも消えるので、変わったら変更の記録に残す
  record_schedule_changes(only: :destroy) { "スタッフを会社の名簿から削除" }

  def destroy
    staff = Staff.find(params[:id])
    reason = params[:reason].to_s
    unless Staff::ROSTER_REMOVAL_REASONS.include?(reason)
      return redirect_to organization_path, alert: "削除する理由（退職した／間違えて登録した）を選んでください。", status: :see_other
    end

    staff.destroy_from_roster!(reason:)
    # この人だけが持っていた資格は消す(Qualification の先頭)
    Qualification.prune_unused!(staff.organization)
    notice =
      if reason == "retired"
        "「#{staff.name}」さんを退職として会社の名簿から削除しました。出勤の記録は残ります。"
      else
        "「#{staff.name}」さんを会社の名簿から削除しました。出勤の記録も消しました。"
      end
    redirect_to organization_path, notice:, status: :see_other
  end

  private

  def allowed_without_site? = true
end
