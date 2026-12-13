class ApplicationController < ActionController::Base
  include Authentication
  # 済んだ日の配置・時間割は見るだけ(WorkDay.closed? の先頭)。断る操作は各コントローラーで refuse_on_closed_day
  include ClosedDayGuard
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern, if: :modern_browser_required?

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  before_action :set_work_date
  before_action :set_site
  before_action :follow_running_night_shift
  before_action :restrict_demo
  before_action :show_plan_choice_once
  helper_method :signup_enabled?, :demo_organization, :rest_history_available?

  # 見本(DemoSite の先頭)で使える画面。ここに無い画面は、URL を直接開いても止める(新しい画面は既定で止まる)。
  # :all はその画面のすべての操作。ログインなしで見られる公開ページ(紹介ページ・規約など)も並べる
  # 見本でログインしたまま開いたら、見本を終えて(消して)からそのまま画面を出すもの
  # (本物のアカウントでログインする・メールのリンクを開く・パスワードを設定し直すとき)
  # (本物のアカウントでログインする・メールのリンクを開く・パスワードを設定し直す・案内メールを止める・
  # 申し込む・法人の申し込みをするとき)。先読み(prefetch)では消さない
  DEMO_ENDING_ACTIONS = {
    "sessions" => %w[new create], "email_verifications" => %w[show], "passwords" => %w[new create edit update],
    "trial_mail_stops" => %w[show create], "registrations" => %w[new create],
    "corporate_applications" => %w[new create thanks]
  }.freeze
  # そのうち、見本を終えずに「この続きから使う」の画面へ回すもの(end_demo_before)
  DEMO_SWITCH_INSTEAD = { "registrations" => "new", "corporate_applications" => "new" }.freeze
  # 見本で開ける日付は、今日の前後 DEMO_DATE_RANGE_DAYS 日まで(DemoSite の先頭)
  DEMO_DATE_RANGE_DAYS = 7
  DEMO_ALLOWED_ACTIONS = {
    "rotations" => :all, "rotation_groups" => :all, "posts" => :all, "ng_pairs" => :all, "qualifications" => :all,
    "schedule_slots" => :all, "work_dates" => :all, "current_sites" => :all,
    "share_links" => :all, "help" => :all, "rest_histories" => :all, "demos" => :all, "day_notes" => :all,
    # 見本の続きから自分の試用に切り替える画面(DemoSwitch の先頭)
    "demo_switches" => :all,
    # 名簿の写真の読み取り(AI。1回ごとに費用がかかる)と CSV の取り込みは止める。エクセルからの貼り付けは使える
    "staffs" => %w[index manage show new create edit update destroy paste_confirm paste_save default_sort
                   grade_settings attend toggle_attendance attendance],
    "sessions" => %w[destroy],
    "landing" => :all, "pages" => :all, "guides" => :all, "templates" => :all, "for_companies" => :all,
    "search_engines" => :all, "shared_schedules" => :all
  }.freeze

  # 試用のあとにプランを選ぶ画面(PlanChoicesController)へ移さない画面。選ぶ画面の行き先(支払い・法人の申し込み)・
  # ログインやメールのリンク・ログインなしで見る公開のページ・運営者の画面
  PLAN_CHOICE_SKIP = %w[
    plan_choices billing corporate_applications for_companies sessions passwords email_verifications trial_mail_stops
    registrations landing pages guides templates search_engines shared_schedules shared_reports stripe_webhooks
    funnels operator_signups demos help feedbacks
  ].freeze

  private

  # 「休憩が少なめの人」(RestHistoriesController)を使えるか。時間割の画面のボタンと、一覧の画面の両方がここを見る。
  # 今はどのプランでも使える。プランで分けるときは、ここだけ変える
  def rest_history_available? = Current.site.present?

  # 試用が終わって最初に画面を開いたとき、管理者を1回だけプランを選ぶ画面へ移す(Organization の先頭)。
  # 画面を開いたとき(GET の HTML)だけ。先読み・Turbo のフレームでは移さない
  def show_plan_choice_once
    return unless request.get? && request.format.html? && !turbo_frame_request?
    return if PLAN_CHOICE_SKIP.include?(controller_name) || DailyPageVisit.prefetch?(request)
    return unless authenticated? && Current.user.admin? && Current.user.organization.plan_choice_due?

    redirect_to plan_choice_path
  end

  # 管理画面は import maps や CSS :has を使うので新しいブラウザに限る。
  # 隊員向けの共有ページ(SharedSchedulesController)は false にして、古いスマホでも開けるようにする
  def modern_browser_required? = true

  # ★ 追加: 編集中の日付(WorkDatesControllerで切り替え)を Current.work_date に
  # 反映する。未選択・不正な値なら今日。
  # 選んだ日付は、選んだその日のうちだけ使う。日をまたいで開いたら今日に戻す
  # (前の日に選んだ日付が残ったまま、翌朝に気づかず前の日の時間割を作ってしまわないように)。
  # 夜勤の最中に自動で前の日にした分は、夜勤の終わりで戻す(follow_running_night_shift)
  def set_work_date
    if session[:night_shift_until].blank? && session[:work_date_chosen_on] != Date.current.iso8601
      clear_work_date!
    end
    Current.work_date = Date.iso8601(session[:work_date].to_s)
  rescue ArgumentError # Date::Error も、長すぎる文字列の ArgumentError もまとめて受ける
    clear_work_date!
    Current.work_date = Date.current
  end

  # 選んだ日付を消して今日に戻す(日をまたいだとき・ログイン/ログアウトのとき)
  def clear_work_date!
    session.delete(:work_date)
    session.delete(:work_date_chosen_on)
    session.delete(:night_shift_until)
    session.delete(:night_shift_site_id)
  end

  # 夜勤の最中(暦の翌朝。例: 22:00〜翌6:00 の班の、翌日の2:00)に画面を開いたときは、いま動いている
  # 夜勤の日(前の日)を既定の作業日にする(夜勤の日付は始まった日。ShiftClock の先頭)。
  # - 前の日にその夜勤の班のコマかメンバーがあるときだけ(RotationGroup.running_night_shift)
  # - 画面を開いたとき(GET)に決め、その日付をセッションに残す。出勤の切り替え・名札の入れ替えなどの操作
  #   (POST/PATCH)は、開いた画面と同じ日付で処理する(5:55 に開いて 6:01 に押しても前の日の分)
  # - 夜勤の終わりを過ぎてから画面を開いたら、今日に戻す。現場を切り替えたときも今日に戻す
  # - 利用者が日付を選んでいれば(WorkDatesController。「今日に切り替える」も)、そちらを使う
  def follow_running_night_shift
    return if Current.site.nil?

    if session[:night_shift_until]
      expired = request.get? && Time.current >= Time.zone.parse(session[:night_shift_until].to_s)
      if expired || session[:night_shift_site_id] != Current.site.id
        clear_night_shift_date!
        Current.work_date = Date.current
      else
        Current.running_night_shift = true
        return
      end
    end
    return if session[:work_date].present? || !request.get?

    night_date, ends_at = RotationGroup.running_night_shift
    return unless night_date

    session[:work_date] = night_date.iso8601
    session[:night_shift_until] = ends_at.iso8601
    session[:night_shift_site_id] = Current.site.id
    Current.work_date = night_date
    Current.running_night_shift = true
  end

  # 夜勤の最中に自動で前の日にした分を取り消す(日付を選んだとき・夜勤が終わったとき)
  def clear_night_shift_date!
    session.delete(:work_date) if session.delete(:night_shift_until)
    session.delete(:night_shift_site_id)
  end

  # ログイン中の人が触れる現場の中から、今の現場(CurrentSitesControllerで切り替え)を
  # Current.site に入れる。現場ごと・会社ごとのデータはこれで絞り込まれる。
  # 触れない現場の ID がセッションに残っていても使わない。
  def set_site
    return unless authenticated?

    Current.tenant_required = true
    sites = Current.user.accessible_sites.order(:id)
    Current.site = sites.find_by(id: session[:site_id]) || sites.first
    return if Current.site || allowed_without_site?

    if Current.user.admin? && !Current.user.organization.sites.exists?
      # 申し込んだばかりで、まだ現場が無い(Signup の先頭)。まず現場の登録へ
      redirect_to new_site_setup_path
    elsif Current.user.admin?
      redirect_to organization_path, alert: "現場を1つ以上登録してください。"
    else
      render plain: "担当の現場がありません。会社の管理者に、担当の現場を設定してもらってください。", status: :forbidden
    end
  end

  # 個人での申し込みを受け付けるか。本番ではメール・支払いのキーを入れてから SIGNUP_ENABLED を付けて開く
  def signup_enabled? = !Rails.env.production? || ENV["SIGNUP_ENABLED"].present?

  # ログイン中の人の会社が見本(DemoSite の先頭)なら、その会社。そうでなければ nil
  def demo_organization
    return @demo_organization if defined?(@demo_organization)

    @demo_organization = (Current.user&.organization if authenticated?)&.then { |organization| organization if organization.demo? }
  end

  # 見本で使えない画面を止め、配置の画面へ戻して「申し込むと使える」と知らせる
  def restrict_demo
    return unless demo_organization
    return end_demo_before(controller_name, action_name) if DEMO_ENDING_ACTIONS[controller_name]&.include?(action_name)

    keep_demo_dates_near_today

    allowed = DEMO_ALLOWED_ACTIONS[controller_name]
    return if allowed == :all || allowed&.include?(action_name)

    message = "見本では使えません。申し込むと使えます。"
    if request.format.json?
      head :forbidden
    else
      redirect_to rotation_path, alert: message, status: :see_other
    end
  end

  # 見本を終えてから、その画面を出す。先読み(prefetch)では消さずに何も返さない。
  # 申し込み・法人の申し込みの画面を開いたときは、見本を確かめなしに消さないよう、「この続きから使う」の
  # 切り替えの画面へ回す(DemoSwitch の先頭。紹介ページ・/for-company からのリンクで開くことがあるため)。
  # 個人の申し込みが閉じているとき(切り替えの画面は出ない。帯のボタンは法人の申し込みへ)と、送信(create)・
  # 見本から来た印の付いた申し込みの画面(切り替えの画面の「見本を使わずに申し込む」のあと)は、今までどおり見本を終える。
  # 見本を終えてから申し込みの画面を出すときは、見本から来た印(utm_source=demo・from=demo)を付けた形で開き直す(Funnel の先頭)
  def end_demo_before(controller, action)
    return head(:no_content) if DailyPageVisit.prefetch?(request)
    if DEMO_SWITCH_INSTEAD[controller] == action && signup_enabled? && params[:from] != "demo"
      return redirect_to(new_demo_switch_path, status: :see_other)
    end

    end_demo!
    if controller == "registrations" && action == "new" && params[:from] != "demo"
      redirect_to signup_path(utm_source: "demo", from: "demo"), status: :see_other
    end
  end

  # 見本では、今日の前後 DEMO_DATE_RANGE_DAYS 日の外の日付を開けない(今日に戻す)。
  # 日付ごとにできる出勤・時間割・共有リンク・メモが、際限なく増えないように
  def keep_demo_dates_near_today
    return if (Current.work_date - Date.current).abs <= DEMO_DATE_RANGE_DAYS

    clear_work_date!
    Current.work_date = Date.current
    flash.now[:alert] = "見本では、今日の前後#{DEMO_DATE_RANGE_DAYS}日までの日付を使えます。今日に戻しました。"
  end

  # 見本を終える(ログインを外し、見本の会社を消す)。このリクエストのあいだも、ログインしていない扱いにする
  def end_demo!
    organization = demo_organization
    terminate_session
    session.delete(:site_id)
    Current.session = nil
    Current.site = nil
    @demo_organization = nil
    DemoSite.destroy!(organization)
  end

  # 現場が1つも無くても開ける画面(会社の設定など)は true にする
  def allowed_without_site? = false

  # 会社の管理者だけが使える画面
  def require_admin
    redirect_to root_path, alert: "会社の管理者だけが使えます。" unless Current.user&.admin?
  end
end
