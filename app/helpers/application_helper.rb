module ApplicationHelper
  JAPANESE_WEEKDAYS = %w[日 月 火 水 木 金 土].freeze

  # 例: 9月1日(火)
  def japanese_date_label(date)
    "#{date.month}月#{date.day}日(#{JAPANESE_WEEKDAYS[date.wday]})"
  end

  # ★ 追加: 編集中の日付を、画面の文言に埋め込む呼び方にする。
  # 今日なら「本日」、明日・昨日はそのまま、それ以外は「9月1日(火)」。
  # (以前は画面の文言が「本日」固定だったが、前日に翌日分を準備できるように
  # したため、実際に編集している日付が分かる表記にする)
  def work_day_word(date = Current.work_date)
    case (date - Date.current).to_i
    when 0  then "本日"
    when 1  then "明日"
    when -1 then "昨日"
    else japanese_date_label(date)
    end
  end
end
