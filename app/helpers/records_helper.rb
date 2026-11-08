module RecordsHelper
  # 記録になる予定の時刻。その日のうちなら「18:30」、翌日なら「翌日 6:00」
  def recordable_time_label(time, date)
    clock = time.strftime("%-H:%M")
    case (time.to_date - date).to_i
    when 0 then clock
    when 1 then "翌日 #{clock}"
    else "#{japanese_date_label(time.to_date)} #{clock}"
    end
  end

  # 例: 鈴木 一郎（S001）。社員番号が無ければ名前だけ。
  # 配置場所などを消す前に先に残した分(先取り)は、時間割から消えた時刻を添える
  def record_person(entry)
    name = entry.staff_name.presence || "（名前なし）"
    label = entry.employee_number.present? ? "#{name}（#{entry.employee_number}）" : name
    entry.early? && entry.created_at ? "#{label}［#{entry.created_at.strftime('%-m/%-d %-H:%M')}に時間割から削除］" : label
  end

  def record_people(entries) = entries.map { |e| record_person(e) }.join("、")
end
