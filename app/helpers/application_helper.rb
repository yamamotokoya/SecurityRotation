module ApplicationHelper
  JAPANESE_WEEKDAYS = %w[日 月 火 水 木 金 土].freeze

  # 例: 9月1日(火)
  def japanese_date_label(date)
    "#{date.month}月#{date.day}日(#{JAPANESE_WEEKDAYS[date.wday]})"
  end
end
