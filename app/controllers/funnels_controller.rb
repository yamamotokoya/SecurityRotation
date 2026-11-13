# 運営者だけが見る数字の画面(/numbers)。LP を見た人から、申し込み・使い始め・支払いまでの数を、
# 期間を選んで見る(数え方は Funnel・DailyPageVisit の先頭)。
# - 見られるのは、運営者の印(users.operator)のある人だけ。印は rake の users:operator で付ける
# - ログインしていない人・運営者でない人には、画面が無いのと同じ「見つからない」(404)を返す
# - 期間は既定で直近30日(今日を含む)。直近7日・今週・先週・今月・先月か、日付を選ぶ(最長 MAX_DAYS 日)
class FunnelsController < ApplicationController
  allow_unauthenticated_access
  before_action :require_operator

  MAX_DAYS = 366
  PRESETS = {
    "30d" => "直近30日", "7d" => "直近7日", "this_week" => "今週", "last_week" => "先週",
    "this_month" => "今月", "last_month" => "先月"
  }.freeze

  def show
    @preset, @range = selected_range
    @funnel = Funnel.new(@range)
  end

  private

  def require_operator
    return if authenticated? && Current.user.operator?

    render file: Rails.public_path.join("404.html"), status: :not_found, layout: false, content_type: "text/html"
  end

  def selected_range
    today = Date.current
    from = parse_date(params[:from])
    to = parse_date(params[:to])
    if from && to
      from, to = to, from if from > to
      to = [ to, today ].min
      from = [ from, to - (MAX_DAYS - 1) ].max
      return [ "custom", from..to ]
    end

    preset = params[:period].presence_in(PRESETS.keys) || "30d"
    range =
      case preset
      when "7d" then (today - 6)..today
      when "this_week" then today.beginning_of_week..today
      when "last_week" then (today - 1.week).beginning_of_week..(today - 1.week).end_of_week
      when "this_month" then today.beginning_of_month..today
      when "last_month" then (today - 1.month).beginning_of_month..(today - 1.month).end_of_month
      else (today - 29)..today
      end
    [ preset, range ]
  end

  def parse_date(value)
    Date.iso8601(value.to_s)
  rescue ArgumentError
    nil
  end

  def allowed_without_site? = true
end
