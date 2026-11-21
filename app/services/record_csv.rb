require "csv"

# 「記録」の画面から書き出す CSV(法人・complimentary だけ。決まりは Organization の先頭)。
#
# - 時間割の記録(schedule): 1行=1コマ。会社に出す日報(その日の配置)に貼る用。
#   日付 → 時間 → 配置場所の順。休憩・待機のコマは「区分」で分かり、配置場所は空
#   (班の欄でどの班の休憩か分かる)。
#   書き写し済みの日は記録(ScheduleRecord)を、まだ書き写していない日(今日など)は
#   記録の画面と同じく、今の時間割と先取りの分を出す
#   夜勤(ShiftClock の先頭): 日付の列は始まった日のまま。開始・終了の列は画面と同じく、
#   日をまたいだ時刻を「翌02:00」と書く(日報に貼ったときに読みやすいように)。
#   「翌02:00」は Excel では文字になり、時刻として計算・並べ替えできないので、最後に
#   実際の日時の「開始日時」「終了日時」(例: 2026/11/14 02:00)の列を足す。Excel はこちらを日時として読む。
#   今までの列の並びは変えない(足した列は最後)
# - 出勤の一覧(attendance): 1行=1人。給与担当に渡す出勤簿の形。
#   出勤日数のあとに期間の日付ごとの列を並べ、出勤した日に「○」。
#   期間内に1日も出勤していない人は出さない。評価(S〜D)は出さない(Staff の先頭)
#   列は 社員番号・氏名・区分・所属先・在籍・退職日・出勤日数・日付ごとの列。
#   会社の名簿から消した人(退職した人)も、期間内に出勤があれば出す。社員番号などは
#   消したときの控え(WorkHistory の先頭)を使い、「在籍」の列を「退職」、「退職日」に
#   名簿から消した日を入れる(名簿にいる人は「在籍」で、退職日は空)。
#   並びは、名簿にいる人を社員番号順に並べたあとに、退職した人を社員番号順に並べる
#   (給与担当が退職した人をまとめて確かめられるように。同じ社員番号で入れ直した人も2行に分かれる)
#
# どちらも渡された現場の分だけ(SiteScoped の絞り込みに加えて site_id でも絞る)。
# Excel で開いても文字化けしないよう、UTF-8 の BOM を付ける。
# 名前・配置場所名などは利用者が入力するので、= + - @ などで始まる値は先頭に ' を付けて
# 式として動かないようにする(CSV インジェクション対策)
class RecordCsv
  BOM = "﻿".freeze
  WEEKDAYS = %w[日 月 火 水 木 金 土].freeze
  FORMULA_PREFIX = /\A[=+\-@\t\r＝＋－＠|]/
  ATTENDED_MARK = "○".freeze
  # 名簿から消した人の控え(WorkHistory)。この組が同じ行を1人とみなす
  RETIRED_COLUMNS = %i[employee_number staff_name staff_type branch_name retired_on].freeze

  attr_reader :site, :range

  def initialize(site, from, to)
    @site = site
    @range = from..to
  end

  def schedule
    build(%w[日付 曜日 現場 ローテーション 開始 終了 区分 配置場所 氏名 社員番号 開始日時 終了日時]) do |csv|
      schedule_entries.each do |entry|
        csv << [ date_text(entry.work_date), WEEKDAYS[entry.work_date.wday], site.name, entry.group_name,
                 entry.start_time, entry.end_time, entry.slot_type_text, (entry.post_name if entry.duty?),
                 entry.staff_name, entry.employee_number, date_time_text(entry.starts_at), date_time_text(entry.ends_at) ]
      end
    end
  end

  def attendance
    dates = range.to_a
    header = %w[社員番号 氏名 区分 所属先 在籍 退職日 出勤日数] + dates.map { |d| "#{d.month}/#{d.day}(#{WEEKDAYS[d.wday]})" }
    histories = WorkHistory.where(site_id: site.id, work_date: range)

    build(header) do |csv|
      (current_attendance(histories) + retired_attendance(histories)).each do |row|
        csv << [ *row.values_at(:employee_number, :name, :staff_type, :branch_name, :status, :retired_on), row[:days].size ] +
               dates.map { |d| ATTENDED_MARK if row[:days].include?(d) }
      end
    end
  end

  private

  # 名簿にいる人(社員番号順)
  def current_attendance(histories)
    days_by_staff = histories.where.not(staff_id: nil).distinct.pluck(:staff_id, :work_date)
                             .group_by(&:first).transform_values { |pairs| pairs.map(&:last).to_set }
    Staff.where(id: days_by_staff.keys, organization_id: site.organization_id)
         .sort_by { |s| number_key(s.employee_number, s.name) }
         .map do |s|
           { employee_number: s.employee_number, name: s.name, staff_type: s.staff_type, branch_name: s.branch_name,
             status: "在籍", retired_on: nil, days: days_by_staff[s.id] }
         end
  end

  # 名簿から消した人(社員番号順)。控えが同じ行を1人にまとめる
  def retired_attendance(histories)
    histories.retired.distinct.pluck(*RETIRED_COLUMNS, :work_date)
             .group_by { |values| values.first(RETIRED_COLUMNS.size) }
             .map do |(number, name, type, branch, retired_on), rows|
               { employee_number: number, name:, staff_type: type, branch_name: branch,
                 status: "退職", retired_on: retired_on && date_text(retired_on), days: rows.map(&:last).to_set }
             end
             .sort_by { |row| [ *number_key(row[:employee_number], row[:name]), row[:retired_on].to_s ] }
  end

  def number_key(employee_number, name) = [ employee_number.nil? ? 1 : 0, employee_number.to_s, name.to_s ]

  def build(header)
    BOM + CSV.generate do |csv|
      csv << header
      yield SafeRows.new(csv)
    end
  end

  # 行を書き込むときに、式として読まれる値を無害にする
  SafeRows = Struct.new(:csv) do
    def <<(row)
      csv << row.map { |value| value.is_a?(String) && value.match?(FORMULA_PREFIX) ? "'#{value}" : value }
    end
  end

  def date_text(date) = date.strftime("%Y/%m/%d")
  def date_time_text(time) = time.strftime("%Y/%m/%d %H:%M")

  def schedule_entries
    record_days = ScheduleRecordDay.where(site_id: site.id, work_date: range)
    recorded_dates = record_days.pluck(:work_date)
    recorded = ScheduleRecord.where(site_id: site.id, schedule_record_day_id: record_days.select(:id)).to_a

    # まだ書き写していない日は、記録の画面と同じく今の時間割 + 先取りの分
    open_dates = range.to_a - recorded_dates
    current =
      if open_dates.any?
        ScheduleSlot.where(work_date: open_dates, rotation_group_id: RotationGroup.where(site_id: site.id).select(:id))
                    .includes(:staff, :post, :rotation_group)
                    .map { |slot| ScheduleRecord.new(ScheduleRecord.attributes_from(slot)) } +
          ScheduleRecord.where(site_id: site.id, work_date: open_dates).early_unattached.to_a
      else
        []
      end

    (recorded + current).sort_by do |e|
      [ e.work_date, e.start_time, e.end_time, e.duty? ? 0 : 1, e.post_name.to_s, e.group_name.to_s, e.staff_name.to_s ]
    end
  end
end
