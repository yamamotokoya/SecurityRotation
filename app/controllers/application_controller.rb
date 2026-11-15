class ApplicationController < ActionController::Base
  include Authentication
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern, if: :modern_browser_required?

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  before_action :set_work_date
  before_action :set_site
  before_action :follow_running_night_shift
  helper_method :signup_enabled?

  private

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
  # - 画面を開いたとき(GET)に決め、その日付をセッションに残す。出勤の切り替え・例外配置などの操作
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

    if Current.user.admin?
      redirect_to organization_path, alert: "現場を1つ以上登録してください。"
    else
      render plain: "担当の現場がありません。会社の管理者に、担当の現場を設定してもらってください。", status: :forbidden
    end
  end

  # 個人での申し込みを受け付けるか。本番ではメール・支払いのキーを入れてから SIGNUP_ENABLED を付けて開く
  def signup_enabled? = !Rails.env.production? || ENV["SIGNUP_ENABLED"].present?

  # 現場が1つも無くても開ける画面(会社の設定など)は true にする
  def allowed_without_site? = false

  # 会社の管理者だけが使える画面
  def require_admin
    redirect_to root_path, alert: "会社の管理者だけが使えます。" unless Current.user&.admin?
  end
end
