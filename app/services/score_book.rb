# 指定日時点の「慣れ度スコア」を、複数のスタッフぶんまとめて計算する。
#
# Staff#score_on は1人ごとに勤務履歴のSQLを発行するため、自動配置や
# 一覧表示のように出勤者全員のスコアを何度も参照する場面では遅くなる。
# ここでは「最後の出勤日」を1回のSQLでまとめて取り、計算式は
# Staff.score_from(Staff#score_on と共通)を使う。
class ScoreBook
  attr_reader :date

  def initialize(staffs, date = Current.work_date)
    @date = date
    @staffs_by_id = staffs.index_by(&:id)
    # スコア補正は現場ごとの記録(site_staffs)にあるので、1人ずつ引かないようまとめて読む
    ActiveRecord::Associations::Preloader.new(records: @staffs_by_id.values, associations: :site_staffs).call
    @last_work_dates = WorkHistory
      .where(staff_id: @staffs_by_id.keys)
      .where("work_date < ?", date)
      .group(:staff_id)
      .maximum(:work_date)
    @scores = {}
  end

  def score(staff)
    return 0 if staff.nil?

    @scores[staff.id] ||= Staff.score_from(
      staff_type: staff.staff_type,
      last_work: @last_work_dates[staff.id],
      date: date,
      adjustment: staff.score_adjustment
    )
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
