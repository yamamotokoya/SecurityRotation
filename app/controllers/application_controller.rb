class ApplicationController < ActionController::Base
  include Authentication
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  before_action :set_work_date

  private

  # ★ 追加: 編集中の日付(WorkDatesControllerで切り替え)を Current.work_date に
  # 反映する。未選択・不正な値なら今日。
  def set_work_date
    Current.work_date = Date.iso8601(session[:work_date].to_s)
  rescue Date::Error
    session.delete(:work_date)
    Current.work_date = Date.current
  end
end
