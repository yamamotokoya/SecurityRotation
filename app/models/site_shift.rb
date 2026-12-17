# 勤務(1日の勤務の区切り。日勤・夜勤、早番・遅番など)。現場ごと(SiteScoped)。
# 設計は notes/design-split-shifts-2026-12-11.md(作り手の決め 2026-12-11)。
#
# ■ 勤務を分けた現場(Site#split_shifts?。勤務が2つ以上)
# 勤務を「1日の中の小さな現場」として扱い、今の1日分の処理(自動配置・時間割・休憩の見込み)を勤務ごとにそのまま回す。
# 今の勤務は Current.site_shift。決まっていれば、次をその勤務に絞る:
# - ローテーション(RotationGroup): 勤務ごとの写し(RotationGroup.for_post!)。利用者には選ばせない。
#   名前は元と同じで、site_shift_id で見分ける。時刻は勤務の時刻、ローテーションの交代の間隔・ローテーション順は勤務ごと(新しい写しは最初の勤務の値で始まる。RotationGroup の先頭)
# - 出勤(Staff.attending_on): 出勤は勤務ごとに1行(work_histories.site_shift_id)。同じ人が同じ日に2つの勤務に入ってよい
#   (作り手の決め 3)。時間が重なる2つの勤務には同じ人を入れない(Staff#attend_on!)
# - その日の配置場所(Post.activated_on): 必要な時間が空の配置場所と、必要な時間が勤務と重なる配置場所だけ
# - 名札の配置(WorkDay): 勤務ごとの行。共有リンク・必要を決めた印・休憩回しの記録は日の行(勤務が空。WorkDay.day_row)
# 休憩回しは勤務をまたがない。重なる時間(早番〜15:00・遅番14:00〜)は引き継ぎとして両方の勤務の人が入る。
# 出勤の上限(無料は1日10人)と評価の日数は、勤務を合わせて人で数える(同じ人が2つの勤務に入っても1人・1日)。
# 夜勤の日付は始まった日(ShiftClock の先頭。今の決まりのまま)。
#
# ■ 名前(name。6文字まで)
# アプリが時刻から付け(auto_name)、利用者が直せる(直したら auto_name を false にする。空にすれば自動に戻る)。
# auto_name の勤務だけ、どれかの勤務を保存・削除するたびに付け直す(SiteShift.name_for):
# - 夜をまたぐ → 夜勤、24時間 → 当務
# - 昼の勤務(夜をまたがない)は始まりの早い順に: 1つ → 日勤、2つ → 早番・遅番、3つ → 早番・中番・遅番、
#   4つ → 早番・中番1・中番2・遅番
# - 同じ名前が重なれば番号を付ける(夜勤1・夜勤2)
#
# ■ 数は最初の版では4つまで(MAX)。変えられるのは会社の管理者と現場の責任者(作り手の決め 9)
class SiteShift < ApplicationRecord
  include SiteScoped

  MAX = 4
  NAME_MAX = 6

  attribute :start_time, WallClockTime.new
  attribute :end_time, WallClockTime.new

  before_validation :fill_auto_name
  validates :name, presence: true, length: { maximum: NAME_MAX, message: "は%{count}文字までにしてください" }
  validates :start_time, :end_time, presence: { message: "を入れてください" }
  validate(on: :create) do
    next unless site

    count = SiteShift.unscoped.where(site_id: site.id).count
    errors.add(:base, "勤務は#{MAX}つまでです") if count >= MAX
  end

  # 時刻を変えたら、その勤務のローテーションの写しの時刻もそろえる(写しの時刻は勤務の時刻。RotationGroup.for_post!)。
  # 作った時間割は前の時刻のままなので、今日以降の済んでいない日で時間割のある日は、その勤務の行に
  # 「時間割が前の配置のまま」の印を付ける(配置の画面で作り直しへ案内する。WorkDay の先頭)。
  # 時刻を変えて、2つの勤務に入っている人が重なるようになったかは Site#shift_overlap_notices で見る(止めない)
  after_update :follow_copies_hours, :mark_schedules_outdated, if: -> { saved_change_to_start_time? || saved_change_to_end_time? }
  after_save { self.class.rename_auto!(site_id) }
  # 消す前に、写しのローテーション(コマは記録へ先に残す)・勤務の名札の配置を消し、出勤は勤務を空にして残す。
  # 現場ごと消すとき(Site#destroy_with_data!)は、現場の分がまとめて消えるので何もしない
  before_destroy :release_rows, unless: :destroyed_by_association
  after_destroy unless: :destroyed_by_association do
    self.class.rename_auto!(site_id)
    # 勤務が1つ以下になったら、分けていない現場に戻す(Site#unsplit!)
    site.unsplit! unless SiteShift.unscoped.where(site_id:).count >= 2
  end

  # [始まり, 終わり](勤務日の0時からの分)。終わりが始まり以前なら翌日の時刻(22:00〜06:00 は 22:00〜翌06:00。
  # 同じ時刻は24時間の当務)
  def window
    from = ShiftClock.minutes(start_time)
    to = ShiftClock.minutes(end_time)
    to += ShiftClock::DAY_MINUTES if to <= from
    [ from, to ]
  end

  def minutes = window.then { |from, to| to - from }

  def crosses_midnight? = window.last > ShiftClock::DAY_MINUTES || full_day?
  def full_day? = minutes == ShiftClock::DAY_MINUTES

  # 「06:00〜15:00」「22:00〜翌06:00」「09:00〜翌09:00（24時間）」
  def hours_label
    from, to = window
    text = "#{ShiftClock.label(from)}〜#{ShiftClock.label(to)}"
    full_day? ? "#{text}（24時間）" : text
  end

  # 時間が重なる勤務か。day_offset: 相手の勤務が何日あとか(前の日の夜勤と今日の早番なら -1)
  def overlaps?(other, day_offset: 0)
    from, to = window
    other_from, other_to = other.window.map { |minute| minute + day_offset * ShiftClock::DAY_MINUTES }
    from < other_to && other_from < to
  end

  # この勤務のローテーションの写し
  def rotation_groups = RotationGroup.unscoped.where(site_id:, site_shift_id: id)

  class << self
    # 時刻から付ける名前(先頭の「名前」)。shifts: その現場の勤務(保存前のものも可)。{ 勤務 => 名前 } を返す
    def name_for(shifts)
      shifts = shifts.to_a
      day_shifts = shifts.reject(&:crosses_midnight?).sort_by { |shift| [ shift.window.first, shift.window.last ] }
      day_names = DAY_NAMES.fetch(day_shifts.size) { DAY_NAMES[MAX] }
      names = shifts.to_h do |shift|
        name = if shift.full_day? then "当務"
        elsif shift.crosses_midnight? then "夜勤"
        else day_names[day_shifts.index(shift)] || "勤務#{day_shifts.index(shift) + 1}"
        end
        [ shift, name ]
      end
      numbered(names, shifts)
    end

    # その現場の auto_name の勤務の名前を付け直す(保存・削除のたび)
    def rename_auto!(site_id)
      shifts = unscoped.where(site_id:).order(:position, :id).to_a
      name_for(shifts).each do |shift, name|
        shift.update_columns(name:) if shift.auto_name? && shift.name != name
      end
    end

    # いまの時刻に動いている勤務(勤務のタブの既定)。前の日に始まった夜勤がまだ続いていればそれ。
    # 重なる時間(引き継ぎ)は、あとから始まった勤務。どれも動いていなければ、今日これから始まる勤務、無ければ最初の勤務
    def current_for(site = Current.site, now: Time.current)
      shifts = unscoped.where(site_id: site.id).order(:position, :id).to_a
      return nil if shifts.empty?

      minute = now.hour * 60 + now.min
      running = shifts.select { |shift| shift.window.first <= minute && minute < shift.window.last }
      running += shifts.select { |shift| shift.window.first <= minute + ShiftClock::DAY_MINUTES && minute + ShiftClock::DAY_MINUTES < shift.window.last }
      running.max_by { |shift| [ shift.window.first, shift.position ] } ||
        shifts.select { |shift| shift.window.first > minute }.min_by { |shift| shift.window.first } ||
        shifts.first
    end

    private

    def numbered(names, shifts)
      counts = names.values.tally
      seen = Hash.new(0)
      shifts.sort_by { |shift| [ shift.window.first, shift.position.to_i, shift.id.to_i ] }.each do |shift|
        name = names[shift]
        next if counts[name] < 2

        seen[name] += 1
        names[shift] = "#{name}#{seen[name]}"
      end
      names
    end
  end

  DAY_NAMES = {
    0 => [],
    1 => %w[日勤],
    2 => %w[早番 遅番],
    3 => %w[早番 中番 遅番],
    4 => %w[早番 中番1 中番2 遅番]
  }.freeze

  private

  # 名前が空なら自動に戻す。自動の勤務は、ほかの勤務と合わせた名前を付ける(保存のあと、全部を付け直す)
  def fill_auto_name
    self.auto_name = true if name.blank?
    return unless auto_name? && start_time && end_time

    others = site ? SiteShift.unscoped.where(site_id: site.id).where.not(id:).to_a : []
    self.name = self.class.name_for(others + [ self ])[self]
  end

  def follow_copies_hours
    rotation_groups.update_all(start_time: WallClockTime.new.cast(start_time), end_time: WallClockTime.new.cast(end_time), updated_at: Time.current)
  end

  def mark_schedules_outdated
    Current.set(site:) do
      dates = ScheduleSlot.unscoped.where(rotation_group_id: rotation_groups.select(:id), work_date: Date.current..)
                          .distinct.pluck(:work_date).reject { |date| WorkDay.closed?(date) }
      WorkDay.unscoped.where(site_id:, site_shift_id: id, date: dates).update_all(schedule_outdated: true, updated_at: Time.current)
    end
  end

  def release_rows
    Current.set(site:, site_shift: self) do
      rotation_groups.find_each(&:destroy!)
    end
    WorkDay.unscoped.where(site_shift_id: id).delete_all
    # 配置場所の必要な勤務からも外す(その勤務だけだった配置場所は、行が無くなって全部の勤務に戻る。Post の先頭)。
    # 残る勤務の全部を選んだことになった配置場所も、行を消す(「全部の勤務を選んだら行を持たない」にそろえる)
    PostSiteShift.unscoped.where(site_shift_id: id).delete_all
    remaining = SiteShift.unscoped.where(site_id:).where.not(id:).ids
    rows = PostSiteShift.unscoped.where(site_shift_id: remaining).pluck(:post_id, :site_shift_id).group_by(&:first)
    covering = rows.select { |_, pairs| (remaining - pairs.map(&:last)).empty? }.keys
    PostSiteShift.unscoped.where(post_id: covering).delete_all if covering.any?
    self.class.release_histories!(WorkHistory.unscoped.where(site_shift_id: id))
  end

  class << self
    # 出勤の行を勤務が空の出勤にする。同じ人・同じ日にほかの出勤の行(ほかの勤務・勤務が空)があれば、
    # その日の出勤はもう残っているので、この行は消す(1日の出勤が2行にならないように)
    def release_histories!(histories)
      histories.find_each do |history|
        others = WorkHistory.unscoped.where(site_id: history.site_id, staff_id: history.staff_id, work_date: history.work_date)
                            .where.not(id: history.id)
        if history.staff_id && others.exists?
          history.delete
        else
          history.update_columns(site_shift_id: nil, updated_at: Time.current)
        end
      end
    end
  end
end
