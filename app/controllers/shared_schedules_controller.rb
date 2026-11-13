# ★ 追加: 隊員向けの閲覧専用ページ(/s/:token)。ログイン不要で、その日の
# 時間割を見るだけ。日替わりの応援隊員にもアカウントを作らずに送れる。
# 表示するのは氏名と持ち場だけで、社員番号・評価(S〜D)・NG理由などは出さない。
class SharedSchedulesController < ApplicationController
  allow_unauthenticated_access
  skip_before_action :set_work_date, :follow_running_night_shift
  layout "shared"

  def show
    # リンクはどの現場のものでも開けるので、まず全現場から探し、その現場に切り替えてから表示する
    @work_day = WorkDay.find_shared(params[:token])
    unless @work_day
      render file: Rails.public_path.join("404.html"), status: :not_found, layout: false
      return
    end
    Current.site = @work_day.site

    # 夜勤の班は、その日(始まった日)の時間割に翌朝までのコマが入る。翌02:00 などが後ろに来るよう、
    # 勤務日の中の時刻で並べる(ShiftClock の先頭)
    slots = ScheduleSlot.where(work_date: @work_day.date).includes(:staff, :post, :rotation_group).order(:start_time, :id).to_a
                        .sort_by.with_index { |slot, i| [ slot.start_minute, i ] }
    @groups = slots.group_by(&:rotation_group).sort_by { |group, _| group.name }
    @staffs = slots.map(&:staff).uniq.sort_by { |staff| staff.name.to_s }
    @selected_staff = @staffs.find { |staff| staff.id == params[:staff_id].to_i }
    @selected_slots = slots.select { |slot| slot.staff_id == @selected_staff.id } if @selected_staff
  end

  private

  # 隊員のスマホは古い機種も多い。このページは HTML と CSS だけで、JavaScript を
  # 使わないので、Rails 標準のブラウザ制限(Safari 17.2 以上など)をかけない
  def modern_browser_required? = false
end
