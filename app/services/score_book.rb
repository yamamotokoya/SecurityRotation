# 指定日時点のスタッフの評価(S〜D)と、配置場所ごとの経験日数を、複数のスタッフぶんまとめて引く。
# (決め方は Staff の先頭のコメント。計算式は Staff.grade_from)
#
# 自動配置・一覧・名札では出勤者全員の評価を何度も見るので、1人ずつSQLを出さず、
# 出勤日数と前の出勤日を1回のSQLでまとめて取る。
class ScoreBook
  attr_reader :date, :site

  def initialize(staffs, date = Current.work_date, site: Current.site || Site.new)
    @date = date
    @site = site
    @staffs_by_id = staffs.index_by(&:id)
    # 手で付けた評価は現場ごとの記録(site_staffs)にあるので、1人ずつ引かないようまとめて読む
    ActiveRecord::Associations::Preloader.new(records: @staffs_by_id.values, associations: :site_staffs).call
    @attendance = WorkHistory
      .where(staff_id: @staffs_by_id.keys)
      .where("work_date < ?", date)
      .group(:staff_id)
      .pluck(:staff_id, Arel.sql("COUNT(DISTINCT work_date)"), Arel.sql("MAX(work_date)"))
      .to_h { |staff_id, days, last_work| [ staff_id, [ days, last_work && Date.parse(last_work.to_s) ] ] }
    @grades = {}
  end

  # その日の評価(Staff::Grade)
  def grade(staff)
    @grades[staff.id] ||= begin
      days, last_work = @attendance.fetch(staff.id, [ 0, nil ])
      Staff.grade_from(days:, last_work:, date:, override: staff.grade_override, site:)
    end
  end

  def rank(staff) = grade(staff).rank
  def a_or_above?(staff) = grade(staff).a_or_above?
  def c?(staff) = grade(staff).c?
  def caution?(staff) = grade(staff).d?

  # 評価が高い順に並べるときの並び方。同じ評価なら、この現場での出勤日数が多い順
  def sort_key(staff)
    [ -rank(staff), -grade(staff).days, staff.id ]
  end

  # ★ 追加: ポストごとの慣れ度。その日より前に、そのポストで勤務した日数
  # (フェーズ1から日付ごとに残している勤務コマを実績として数える。
  # 休憩・待機のコマは数えない)
  def experience(staff, post)
    return 0 if staff.nil? || post.nil?

    experience_counts.fetch([ staff.id, post.id ], 0)
  end

  def first_time?(staff, post)
    experience(staff, post).zero?
  end

  # スタッフ1人ぶんの { post_id => 経験日数 }
  def experiences_for(staff)
    experience_counts.each_with_object({}) do |((staff_id, post_id), count), h|
      h[post_id] = count if staff_id == staff.id
    end
  end

  private

  def experience_counts
    @experience_counts ||= ScheduleSlot
      .duty
      .where(staff_id: @staffs_by_id.keys)
      .where.not(post_id: nil)
      .where("work_date < ?", date)
      .group(:staff_id, :post_id)
      .distinct
      .count(:work_date)
  end
end
