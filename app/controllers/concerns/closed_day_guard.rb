# 済んだ日(WorkDay.closed? の先頭)の配置・時間割を変える操作を、サーバー側で断る。
#
#   refuse_on_closed_day only: %i[daily_plan update]
#
# 断ったときは、ドラッグ・マスの操作(JSON で送る)には 422 と一言を返し、
# ボタン・フォーム(HTML)には上の帯(flash)に一言を出して元の画面へ戻す。
# どの日かは closed_day_date(既定は編集中の日付。時間割のマスの操作は、そのマスの日付)。
# 画面の側は work_day_closed? を見て、変える道具(ボタン・ドラッグの取っ手・スイッチ)を出さない
module ClosedDayGuard
  extend ActiveSupport::Concern

  included do
    helper_method :work_day_closed?
  end

  class_methods do
    def refuse_on_closed_day(only:)
      before_action :refuse_closed_day, only:
    end
  end

  private

  def closed_day_date = Current.work_date

  # 同じ画面の中で何度も聞くので、日付ごとに1回だけ確かめる
  def work_day_closed?(date = closed_day_date)
    (@closed_days ||= {}).fetch(date) { @closed_days[date] = Current.site.present? && WorkDay.closed?(date) }
  end

  def refuse_closed_day
    date = closed_day_date
    return unless work_day_closed?(date)

    message = WorkDay.closed_message(date)
    if json_operation?
      render json: { status: "error", message: }, status: :unprocessable_entity
    else
      redirect_back fallback_location: rotation_path, alert: message, status: :see_other
    end
  end

  # ドラッグ・マスの操作は JSON で送る(drag_controller.js など)。ボタン・フォームはふつうの送信
  def json_operation? = request.format.json? || request.content_mime_type&.json?
end
