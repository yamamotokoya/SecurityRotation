# ★ 追加: 隊員向けの閲覧専用ページ(/s/:token)。ログイン不要で、その日の
# 時間割を見るだけ。日替わりの応援隊員にもアカウントを作らずに送れる。
# 表示するのは氏名と持ち場だけで、社員番号・評価(S〜D)・NG理由などは出さない。
class SharedSchedulesController < ApplicationController
  # 表(班・配置場所)は、自動配置の画面・時間割の画面と同じ順に並べる
  include RotationDisplayOrder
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
    slots_by_group = slots.group_by(&:rotation_group)
    @groups = sort_groups_like_rotation(slots_by_group.keys.sort_by(&:name), @work_day.date).map { |group| [ group, slots_by_group[group] ] }
    # その人がほかの表(別の班・別の配置場所)に入っている時間を、空きに見えないよう薄く出すためのコマ。
    # 夜勤は翌朝まで続くので、前の日・次の日のコマも実際の日時で重ねて見る
    # 人ごとに [実際の日時の範囲, コマ] を先に作っておく(空いたマスごとに作り直さない)
    @elsewhere_by_staff = ScheduleSlot.where(work_date: (@work_day.date - 1)..(@work_day.date + 1), staff_id: slots.map(&:staff_id).uniq)
                                      .includes(:post, :rotation_group).group_by(&:staff_id)
                                      .transform_values { |staff_slots| staff_slots.map { |slot| [ slot.real_range, slot ] } }
    @staffs = slots.map(&:staff).uniq.sort_by { |staff| staff.name.to_s }
    @selected_staff = @staffs.find { |staff| staff.id == params[:staff_id].to_i }
    @selected_slots = slots.select { |slot| slot.staff_id == @selected_staff.id } if @selected_staff
  end

  private

  # 隊員のスマホは古い機種も多い。このページは HTML と CSS だけで、JavaScript を
  # 使わないので、Rails 標準のブラウザ制限(Safari 17.2 以上など)をかけない
  def modern_browser_required? = false
end
