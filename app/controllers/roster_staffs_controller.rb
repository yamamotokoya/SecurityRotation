# 会社の名簿からスタッフを消す(会社の管理者だけ)。全現場の出勤・時間割からも消える
class RosterStaffsController < ApplicationController
  include ScheduleChangeRecording
  before_action :require_admin
  # 編集中の日の時間割からも消えるので、変わったら変更の記録に残す
  record_schedule_changes(only: :destroy) { "スタッフを会社の名簿から削除" }

  def destroy
    staff = Staff.find(params[:id])
    staff.destroy_from_roster!
    redirect_to organization_path, notice: "「#{staff.name}」さんを会社の名簿から削除しました。", status: :see_other
  end

  private

  def allowed_without_site? = true
end
