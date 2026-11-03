# スタッフ一覧の並べ替え。スコアは計算で出すので、DB ではなくここでまとめて並べる
class StaffListOrder
  KEYS = {
    "name" => "名前順（あいうえお）",
    "employee_number" => "社員番号順",
    "attendance" => "出勤が多い順",
    "score" => "スコアが高い順"
  }.freeze
  ATTENDANCE_DAYS = 30

  attr_reader :key

  def initialize(staffs, key:, score_book:, date: Current.work_date)
    @staffs = staffs.to_a
    @key = KEYS.key?(key) ? key : "name"
    @score_book = score_book
    @date = date
  end

  def sorted
    case key
    when "employee_number" then @staffs.sort_by { |s| [ s.employee_number.nil? ? 1 : 0, natural_key(s.employee_number), name_key(s) ] }
    when "attendance" then @staffs.sort_by { |s| [ -attendance_count(s), name_key(s) ] }
    when "score" then @staffs.sort_by { |s| [ -@score_book.score(s), name_key(s) ] }
    else @staffs.sort_by { |s| name_key(s) }
    end
  end

  # この現場で、選んでいる日までの直近 ATTENDANCE_DAYS 日に出勤した日数
  def attendance_count(staff)
    attendance_counts.fetch(staff.id, 0)
  end

  private

  def attendance_counts
    @attendance_counts ||= WorkHistory
      .where(staff_id: @staffs.map(&:id), work_date: (@date - (ATTENDANCE_DAYS - 1))..@date)
      .group(:staff_id)
      .distinct
      .count(:work_date)
  end

  # ふりがながある人をあいうえお順に先に並べ、ない人は漢字の氏名の順で後ろにまとめる
  def name_key(staff)
    [ staff.name_kana.nil? ? 1 : 0, staff.name_kana.to_s, staff.name.to_s ]
  end

  # 「9」が「10」より前に来るよう、数字の部分は数として比べる
  def natural_key(value)
    value.to_s.scan(/\d+|\D+/).map { |part| part.match?(/\A\d/) ? [ 0, part.to_i, part ] : [ 1, 0, part ] }
  end
end
