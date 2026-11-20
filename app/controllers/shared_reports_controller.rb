# スタッフからの報告を送る画面(/s/:token/report)。ログイン不要で、時間割の共有リンクの画面からたどる。
# くわしい仕様は StaffReport の先頭。
# - 受け付けるのは、共有リンクのトークンが今も使えて(作り直した古いリンクは不可)、
#   その現場の受け付けがオンのときだけ。オフなら画面も出さず、送られても保存しない
# - 同じ現場に、同じ送り元から10分に3件まで(IPv6 は /64 に丸めて数える)。送り元に関係なく、
#   1つの現場に1時間で30件まで。超えたら書いた文章を残したまま、あけて送るよう知らせる
# - ログインなしでも、ふつうのフォームと同じく CSRF の確かめ(authenticity_token)を通す。
#   画面を開いたまま時間がたって確かめに失敗したときは、書いた文章を残してもう一度送ってもらう
class SharedReportsController < ApplicationController
  allow_unauthenticated_access
  skip_before_action :set_work_date, :set_site, :follow_running_night_shift
  layout "shared"
  rescue_from ActionController::InvalidAuthenticityToken, with: :ask_to_send_again
  before_action :set_shared_work_day

  # 送ったあとは、ここへ戻って「送りました」を出す(送るときの画面ではお礼を出さない)
  def new
    @sent_message = flash[:notice]
    @report = StaffReport.new
  end

  def create
    @report = StaffReport.new(**report_params, work_date: @work_day.date)
    ip_digest = StaffReport.digest_ip(request.remote_ip)
    if StaffReport.too_many_from?(ip_digest) || StaffReport.too_many_for_site?
      flash.now[:alert] = "短い時間に続けて送られたため、受け付けませんでした。10分ほどあけてから、もう一度送ってください。"
      return render :new, status: :too_many_requests
    end

    @report.ip_digest = ip_digest
    if @report.save
      redirect_to shared_report_path(params[:token]), notice: "送りました。ありがとうございます。"
    else
      render :new, status: :unprocessable_content
    end
  end

  private

  # 共有リンクの日(WorkDay)と現場を決める。リンクが使えない・受け付けがオフなら、ここで止める
  def set_shared_work_day
    @work_day = WorkDay.find_shared(params[:token])
    unless @work_day
      render file: Rails.public_path.join("404.html"), status: :not_found, layout: false
      return
    end
    Current.site = @site = @work_day.site
    # 見本(DemoSite の先頭)の現場・試用のあとに使えなくなった現場(Organization の先頭)では受け付けない
    organization = @site.organization
    render :closed, status: :not_found unless @site.staff_reports_enabled? && !organization.demo? && organization.site_usable?(@site)
  end

  # 本文と名前だけを受け取る。形が違う(staff_report が文字列など)ときは空として扱う
  def report_params
    submitted = params[:staff_report]
    return {} unless submitted.is_a?(ActionController::Parameters)

    submitted.permit(:body, :reporter_name).to_h.symbolize_keys
  end

  # 画面を開いてから時間がたつなどで、送信の確かめに失敗したとき。書いた文章は消さずに画面へ戻す
  def ask_to_send_again
    set_shared_work_day
    return if performed?

    @report = StaffReport.new(**report_params)
    flash.now[:alert] = "送れませんでした。お手数ですが、もう一度「送る」を押してください。"
    render :new, status: :unprocessable_content
  end

  # 共有リンクの画面と同じく、古いスマホでも開けるようにする
  def modern_browser_required? = false
end
