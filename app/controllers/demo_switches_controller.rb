# 見本の続きから自分の試用に切り替える画面(決まりは DemoSwitch・DemoSite の先頭)。
# - 開ける(GET /demo/switch/new): 見本でログインしている人だけ。見本の帯の「この続きから使う」から。
#   本物のアカウントの人は配置の画面へ、ログインしていない人は申し込みの画面へ。
#   個人の申し込みが閉じているとき(signup_enabled? が false)は無い画面にする(申し込みの画面と同じ)
# - 切り替える(POST /demo/switch): 申し込みと同じく、同じ IP から1時間に10回まで(rate_limit)・
#   見えない入力欄(website)に何か入っていたら、何もせずに配置の画面へ戻す(ロボットには成功したように見せる)。
#   切り替えたら、見本のログイン(見本の期限で切れる cookie)を消して、ふつうのログインに替え、確認のメールを送る
# - 期限を過ぎた見本: ログインが外れる(cookie も見本の期限で切れる)ので、ログインしていなければ申し込みの画面へ案内する。
#   切り替えの途中で期限が来たとき・そのあいだにジョブが見本を消したときも、見本を終えて(ログインを外して)申し込みの画面へ
# - /numbers: 切り替えの画面を開いた数を、見本ごとに1回だけ数える(page「demo_switch_page」)
class DemoSwitchesController < ApplicationController
  # 閉じているときは、ログインしていなくても無い画面にする(ログインの確かめより先に)
  prepend_before_action :require_signup_enabled
  before_action :require_demo
  rate_limit to: 10, within: 1.hour, only: :create,
    with: -> { redirect_to new_demo_switch_path, alert: "申し込みの回数が多すぎます。しばらくしてから再度お試しください。" }

  EXPIRED_MESSAGE = "見本の時間（#{Organization::DEMO_HOURS}時間）が終わったため、続きから使えませんでした。お手数ですが、こちらから申し込んでください。".freeze
  COUNTED_KEY = :demo_switch_counted

  def new
    @switch = DemoSwitch.for(Current.user)
    count_page_once
  end

  def create
    @switch = DemoSwitch.new(switch_params.to_h.merge(FirstTouch.attributes(cookies)).merge(user: Current.user))
    return redirect_to(rotation_path) if @switch.bot?

    if @switch.save
      switched!
    elsif @switch.expired?
      end_demo!
      redirect_to signup_path(utm_source: "demo", from: "demo"), alert: EXPIRED_MESSAGE
    elsif @switch.already_switched?
      redirect_to rotation_path
    else
      render :new, status: :unprocessable_content
    end
  end

  private

  def switch_params
    params.expect(demo_switch: %i[email_address password terms_agreed website site_name start_time end_time clear_staff])
  end

  def switched!
    user = @switch.user.reload
    # 見本のログイン(見本の期限で切れる cookie)を消し、ふつうのログインにする
    user.sessions.destroy_all
    Current.session = nil
    start_new_session_for(user)
    session.delete(COUNTED_KEY)
    @demo_organization = nil
    UserMailer.email_verification(user).deliver_later
    organization = user.organization
    notice = "見本の続きから、自分の現場「#{organization.name}」として使い始めました。" \
             "#{Organization.trial_label}（#{helpers.japanese_date_label(organization.trial_ends_at.to_date)}まで）は、" \
             "法人プランと同じく、すべての機能を無料で使えます。確認のメールを送りました。"
    redirect_to rotation_path, notice:
  end

  def count_page_once
    organization_id = demo_organization.id
    return if session[COUNTED_KEY] == organization_id || DailyPageVisit.prefetch?(request)

    session[COUNTED_KEY] = organization_id
    DemoSite.count!("demo_switch_page")
  end

  def require_signup_enabled
    head :not_found unless signup_enabled?
  end

  def require_demo
    redirect_to rotation_path unless demo_organization
  end

  # ログインしていないとき(見本の期限を過ぎて、見本の cookie が切れた・Authentication がログインを外した)は、
  # ログインの画面ではなく申し込みの画面へ。期限を過ぎた見本のログインで開いたと分かるときだけ、そのことを知らせる
  def request_authentication
    path = signup_path(utm_source: "demo", from: "demo")
    @demo_expired ? redirect_to(path, alert: EXPIRED_MESSAGE) : redirect_to(path)
  end

  def allowed_without_site? = true
end
