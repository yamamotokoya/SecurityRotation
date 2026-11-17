require "useragent" # 古いブラウザの判定(BrowserBlocker)が使う。allow_browser の判定より先に呼ぶこともあるので、ここで読み込む

# 登録なしで触れる見本を始める・終える(決まりは DemoSite の先頭)。
# - 始める(POST /demo): 紹介ページのボタンから。訪問者ごとに見本の会社を作り、ログインさせて自動配置の画面へ
# - 終える(DELETE /demo): 見本の帯の「申し込む」・上の帯の「見本を終える」から。見本の会社をその場で消し、
#   申し込みの画面(next=signup)か紹介ページへ
class DemosController < ApplicationController
  allow_unauthenticated_access
  rate_limit to: DemoSite::RATE_PER_IP, within: 1.hour, only: :create,
    with: -> { redirect_to landing_path, flash: { demo_notice: BUSY_MESSAGE } }

  BUSY_MESSAGE = "見本の用意が混み合っています。しばらくしてからもう一度お試しください。すぐに使ってみたいときは、無料のお試しに申し込めます。".freeze

  def create
    # ログイン中(本物のアカウント・始めた見本)なら、新しく作らずにその画面へ
    return redirect_to rotation_path if authenticated?
    # ロボット(ブラウザの種類・見えない入力欄)には作らない(紹介ページへ戻すだけ)
    return redirect_to landing_path if robot?
    # 見本の画面(自動配置など)は新しいブラウザが要る(ApplicationController の allow_browser)。
    # 古いブラウザでは見本を作っても開けないので、作る前に OS の更新の案内を出す
    return render_unsupported_browser if unsupported_browser?
    return refuse_as_busy unless DemoSite.available?

    user = DemoSite.create!
    start_demo_session_for(user)
    DemoSite.count!("demo")
    redirect_to rotation_path, notice: "見本の現場を用意しました。「見本の手順」に沿って、出勤を選ぶところから試してください。"
  end

  def destroy
    return redirect_to root_path unless demo_organization

    end_demo!
    redirect_to after_demo_path, status: :see_other
  end

  private

  def robot?
    ua = request.user_agent.to_s
    ua.blank? || ua.match?(DailyPageVisit::BOT_PATTERN) || params[:website].present?
  end

  # 混み合いで断った(DemoSite.available? が false)。/numbers に回数を出す。
  # 同じ IP からの回数の制限(rate_limit)で断ったときは、ロボットや連打なので数えない
  def refuse_as_busy
    DemoSite.count!("demo_busy")
    redirect_to landing_path, flash: { demo_notice: BUSY_MESSAGE }
  end

  # 「申し込む」から来たら申し込みの画面へ(見本から来た印を付ける。/numbers の数え方は Funnel の先頭)。
  # 個人の申し込みが閉じているあいだは法人の申し込みへ
  def after_demo_path
    return landing_path unless params[:next] == "signup"

    signup_enabled? ? signup_path(utm_source: "demo", from: "demo") : apply_path(type: "corporate", utm_source: "demo")
  end

  # 紹介ページは LINE などのアプリ内ブラウザからも開くので、見本を始めるところも古いブラウザを止めない
  def modern_browser_required? = false

  def unsupported_browser?
    ActionController::AllowBrowser::BrowserBlocker.new(request, versions: :modern).blocked?
  end

  def render_unsupported_browser
    render file: Rails.public_path.join("406-unsupported-browser.html"), status: :not_acceptable, layout: false, content_type: "text/html"
  end

  def allowed_without_site? = true
end
