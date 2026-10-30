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
end
