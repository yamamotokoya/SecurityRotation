# ★ 追加: 隊員向けの閲覧専用ページ(/s/:token)。ログイン不要で、その日の
# 時間割を見るだけ。日替わりの応援隊員にもアカウントを作らずに送れる。
# 表示するのは氏名と持ち場だけで、社員番号・評価(S〜D)・NG理由などは出さない。
class SharedSchedulesController < ApplicationController
  # 表(班・配置場所)は、配置の画面・時間割の画面と同じ順に並べる
  include RotationDisplayOrder
  allow_unauthenticated_access
  skip_before_action :set_work_date, :follow_running_night_shift
  layout "shared"
  helper_method :day_time_label

  def show
    # リンクはどの現場のものでも開けるので、まず全現場から探し、その現場に切り替えてから表示する
    @work_day = WorkDay.find_shared(params[:token])
    # 期限を過ぎた見本(DemoSite の先頭)の共有リンクは、消す前でも見つからない扱いにする
    @work_day = nil if @work_day&.site&.organization&.demo_expired?
    # 試用のあとに使えなくなった現場(お試し中に作った2つ目以降の現場。Organization の先頭)の共有リンクも開かない
    @work_day = nil if @work_day && !@work_day.site.organization.site_usable?(@work_day.site)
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
    # 勤務を分けた現場(SiteShift の先頭)は、リンクは1日1つのまま、勤務の順に並べて「早番 07:00〜15:00」の見出しで分ける
    @shifts_by_id = @work_day.site.split_shifts? ? @work_day.site.shift_list.index_by(&:id) : {}
    if @shifts_by_id.any?
      order = @shifts_by_id.keys
      @groups = @groups.each_with_index.sort_by { |(group, _), i| [ order.index(group.site_shift_id) || -1, i ] }.map(&:first)
    end
    # その人がほかの表(別の班・別の配置場所)に入っている時間を、空きに見えないよう薄く出すためのコマ。
    # 夜勤は翌朝まで続くので、前の日・次の日のコマも実際の日時で重ねて見る
    # 人ごとに [実際の日時の範囲, コマ] を先に作っておく(空いたマスごとに作り直さない)
    @elsewhere_by_staff = ScheduleSlot.where(work_date: (@work_day.date - 1)..(@work_day.date + 1), staff_id: slots.map(&:staff_id).uniq)
                                      .includes(:post, :rotation_group).group_by(&:staff_id)
                                      .transform_values { |staff_slots| staff_slots.map { |slot| [ slot.real_range, slot ] } }
    @staffs = slots.map(&:staff).uniq.sort_by { |staff| staff.name.to_s }
    # 全体の休憩回しの人(班をまたいで全部の班を回る人)はどの班にも属さないので、班の表には出さず、
    # 「全体の休憩回し」の表にまとめる(責任者の画面と同じ考え方。RotationGroupsHelper#shared_reliever_ids_on)
    # 班ごとに見る(勤務を分けた現場で、ほかの勤務のまとまりの休憩回しの人を、この勤務の表に混ぜない)
    @relief_ids_by_group = SharedReliefScheduler.shared_reliever_ids_by_group(@work_day.site_id, @work_day.date)
    @relief_slots = slots.select { |slot| @relief_ids_by_group[slot.rotation_group_id].include?(slot.staff_id) }
    # 同じ会社の別の現場(応援)に入っている時間。行き先は出さず「別の現場」とだけ出す
    other_site_slots = other_site_slots_by_staff(@staffs, @work_day)
    @other_site_ranges_by_staff = other_site_slots.transform_values { |staff_slots| staff_slots.map(&:real_range) }
    @selected_staff = @staffs.find { |staff| staff.id == params[:staff_id].to_i }
    @selected_slots = slots.select { |slot| slot.staff_id == @selected_staff.id } if @selected_staff
    @selected_timeline = selected_timeline(@selected_slots, other_site_slots[@selected_staff.id], @work_day.date) if @selected_staff
  end

  private

  # 同じ会社のほかの現場(応援)に入っているコマ。人ごとにまとめて先に読む(空いたマスごとに探さない)。
  # ログインなしの画面なので、行き先(現場名・配置場所名・班名)は読まない・出さない(時間だけ使う)。
  # - スタッフは会社ごとなので、この現場と同じ会社のスタッフ・同じ会社の現場のコマだけを見る
  #   (ほかの会社のデータは混ぜない)
  # - 夜勤は翌朝まで続くので、「ほかの持ち場」と同じく前の日・次の日のコマも実際の日時で重ねて見る
  # - コマは今の現場で絞られている(ScopedThroughParent)ので、その絞り込みだけを外し、
  #   現場は自分で「同じ会社の、この現場以外」に限る
  def other_site_slots_by_staff(staffs, work_day)
    site = work_day.site
    staff_ids = staffs.select { |staff| staff.organization_id == site.organization_id }.map(&:id)
    return {} if staff_ids.empty?

    other_site_ids = Site.where(organization_id: site.organization_id).where.not(id: site.id).select(:id)
    group_ids = RotationGroup.unscoped.where(site_id: other_site_ids).select(:id)
    ScheduleSlot.unscoped.where(rotation_group_id: group_ids, staff_id: staff_ids,
                                work_date: (work_day.date - 1)..(work_day.date + 1))
                .group_by(&:staff_id)
  end

  # 名前を選んだときの1日の流れ。この現場のコマに、別の現場に入っている時間を「別の現場」として
  # 時刻順に差し込む(続いているコマは1つにまとめる)。前の日・次の日のコマは、この日の勤務と重なる分だけ。
  # 並びはコマ(ScheduleSlot)か、別の現場の時間(実際の日時の範囲)
  def selected_timeline(own_slots, other_slots, date)
    own_ranges = own_slots.map(&:real_range)
    other_ranges = other_slots.to_a.select { |slot| slot.work_date == date || own_ranges.any? { |range| ScheduleSlot.ranges_overlap?(range, slot.real_range) } }
                              .map(&:real_range).sort_by(&:begin)
                              .each_with_object([]) do |range, merged|
                                if merged.last && merged.last.end >= range.begin
                                  merged[-1] = merged.last.begin...[ merged.last.end, range.end ].max
                                else
                                  merged << range
                                end
                              end
    items = own_slots.map { |slot| [ slot.real_range.begin, slot ] } + other_ranges.map { |range| [ range.begin, range ] }
    items.sort_by.with_index { |(at, _), i| [ at, i ] }.map(&:last)
  end

  # 実際の日時を、この勤務日の中の時刻(「08:00」「翌02:00」。前の日なら「前日22:00」)にする。
  # 次の日の夜勤が翌々日の朝まで続くときは「翌々06:00」(「翌06:00」と書くと1日ずれる)
  def day_time_label(time)
    minute = ((time - ShiftClock.at(@work_day.date, 0)) / 60).round
    day = ShiftClock::DAY_MINUTES
    if minute.negative?
      "前日#{ShiftClock.label(minute + day)}"
    elsif minute >= 2 * day
      "翌々#{ShiftClock.label(minute - 2 * day)}"
    else
      ShiftClock.label(minute)
    end
  end

  # 隊員のスマホは古い機種も多い。このページは HTML と CSS が中心で、JavaScript は今のコマの色を
  # 1分ごとに置き直す小さなものだけ(古い端末でも動く書き方。動かなくても開いた時刻のコマには色が付く)。
  # なので Rails 標準のブラウザ制限(Safari 17.2 以上など)をかけない
  def modern_browser_required? = false
end
