# 契約・支払いの単位になる会社。現場・ユーザー・スタッフの名簿・資格を持つ
#
# プラン(1日の出勤人数は1現場あたり):
#
# 2026-12-08 作り手の決め: 個人プランの新規受付を終了。料金は無料と法人のみ。既存の支払い中の会社は据え置き。
#   (収益は法人からしか成り立たない。月500円の道があると「会社に頼む」流れに乗らないため)
#   - 自分で申し込む入口(/signup → お試し → 無料)は残す。plan の値 personal は「自分で申し込んだ会社
#     (お試し・無料。2026-12-08 より前からの個人プランの支払い中も)」として使い続ける(名前は変えない)
#   - 止めたのは、新しく個人プランに申し込む道だけ: BillingController#checkout は、定期支払いを持たない会社
#     (試用中・無料・解約した会社)からは受け付けず、会社に渡す1枚(/for-company)へ回す。試用中に支払いを先に
#     登録する道も止めた。画面・メールから個人プランへのボタン・案内・価格を外した(選ぶ画面は法人と無料の2つ)
#   - 支払い中の会社(paid?)は今まで通り: 1日 PERSONAL_ATTENDANCE_LIMIT 人まで・記録 RECORD_VIEW_DAYS_PERSONAL 日、
#     Webhook・StripeSubscriptionSync・解約予定のメール・カスタマーポータル・PersonalSubscriptionStopper・
#     年払いの値引き(CorporateApplication#switch_discount?)はそのまま動く。解約すると無料プランになり、もう申し込み直せない
#
# - personal(自分で申し込んだ会社): お試しのあとは、現場は PERSONAL_SITE_LIMIT つ、ログインする
#   管理者は PERSONAL_USER_LIMIT 人まで。
#   - お試し(試用)の日にち(日本時間の日付で数える。申し込んだ日が1日目):
#     - 申し込んだ日時を trial_started_at に残す。試用の終わり(trial_ends_at)は TRIAL_DAYS 日目の 23:59:59
#     - 試用中(14日目の終わりまで)に、SURVEY_FROM_DAY 日目から出るアンケート(Feedback の先頭)に答えると、
#       試用を申し込んだ日から TRIAL_DAYS + TRIAL_EXTENSION_DAYS 日目の 23:59:59 まで延ばす(extend_trial!)。
#       1社1回(trial_extended_at)。会社の行をロックしてから確かめるので、二度押し・同時に送っても1回だけ。
#       試用が終わってから答えても延ばさない(猶予なし)。延ばした先が今の終わりより後のときだけ延ばす
#       (前の決まり=30日で申し込んだ会社は、延ばした先のほうが早いので延ばさない)
#     - 延ばしたときに Stripe の定期支払いが試用中(trialing)なら、Stripe の試用の終わりも同じ日時にずらす
#       (StripeTrialExtensionJob。すでに請求済み(active)の会社は Stripe を触らない)
#     - trial_started_at が空の会社(この決まりの前に作った試験の行など)は、試用の終わる日を TRIAL_DAYS 日目とみなして
#       申し込んだ日を逆算する(signup_date)
#   - お試し中は、法人プランと同じく使える(corporate_features?): 現場・ログインできる人を足せる、CSV の書き出し・
#     トラブル報告が使える、記録を見られる期間の制限なし、出勤の人数の上限なし。支払いを先に登録していても同じ
#     (2026-12-08 から試用中に支払いを登録する道は無い。それより前に登録した会社のため)
#   - お試しのあと(無料プラン・個人プランの支払い中のどちらも)は、法人の機能を今までの個人と同じ扱いに戻す。
#     試用中に作ったデータは消さないが、使い続けられないようにする(課金の抜け道を作らない):
#     - 現場: いちばん先に作った現場(作った日時がいちばん早い現場)だけ使える(usable_sites)。ほかの現場は会社の設定に
#       「法人プランで使えます」と出し、切り替え・共有リンク・スタッフからの報告では開けない。
#       名前の変更・削除はできる(削除すると、残った中でいちばん先に作った現場が使える。使えるのは常に1つ)
#     - ログインできる人: いちばん先に登録した管理者(作った日時がいちばん早い admin)だけログインできる(login_allowed?)。
#       ほかの人はログインの画面で止め、ログインしたままの人も次に画面を開いたときにログアウトして
#       「会社の管理者が法人プランにすると使えます」と出す。管理者は、その人の削除・設定の変更はできる。
#       個人プランでは、いちばん先に登録した管理者(primary_admin_id)を現場の責任者に変えられない(User の検証)。
#       試用中に足した管理者が本人を責任者に変え、試用のあと本人が締め出されることが無いように。
#       いちばん先の管理者を削除したときは、次に古い管理者がログインできる
#     - 法人から個人に戻した会社(rake の organizations:personal)・試用の日の無い個人の会社も同じ扱い
#     - トラブル報告: 今の個人と同じく、一覧に法人プランの案内だけを出す(管理者は削除だけできる。TroubleReportAccess)
#     - CSV の書き出しは止め、記録を見られる期間は無料プラン・個人プランの日数に戻す
#     法人プランに切り替えれば(rake の organizations:corporate)、残っていたデータはそのまま全部使える
#   - お試しのあと、支払いが無ければ無料プラン。1日の出勤 FREE_ATTENDANCE_LIMIT 人まで
#   - お試しが終わって最初に管理者が画面を開いたとき、1回だけ「プランを選ぶ画面」を全面で出す
#     (PlanChoicesController。試用の終わりから PLAN_CHOICE_DAYS 日のうち。会社に頼む → /for-company、
#     法人の申し込み → /apply、無料 → そのまま。個人は 2026-12-08 に選べなくした)。出したあとは、選ぶまで PLAN_CHOICE_BANNER_DAYS 日、上の帯に「プランを選ぶ」を出す。
#     選ばなければ無料プランのまま。支払いを登録した会社・法人・見本には出さない
#   - 個人プラン(2026-12-08 より前に申し込んだ会社だけ。新規受付は終了): 月 MONTHLY_PRICE_YEN 円を払っていれば、
#     1日の出勤 PERSONAL_ATTENDANCE_LIMIT 人まで(カード払い。前は Stripe Checkout で申し込んだ)
#   - 解約予定: Stripe のカスタマーポータルで「期間の終わりに解約」すると、cancel_at_period_end を
#     立て、終わる日を cancel_at に入れる(Stripe の cancel_at が無ければ current_period_end)。
#     終わる日までは今まで通り使える(お試し中ならお試しのまま、支払い中なら個人プランのまま。
#     paid?・in_trial? の判定は変えない)。終わる日に Stripe から解約(customer.subscription.deleted)
#     が届き、subscription_status が canceled になれば無料プランになる。
#     解約予定になったとき・取り消したときは、会社の管理者全員にお知らせのメールを送る
#     (StripeSubscriptionSync で、保存済みの値と Stripe の最新の値が変わったときだけ)
#   - 選ぶ画面は「会社に頼む」が中心(2026-12-02。仕事の道具に個人で月額を払う人は少ないので、収益は法人から取る):
#     - 目立たせる(オレンジの)ボタンは、人数に関係なく「会社に頼む」の1つだけ。押すと法人を選んだ扱い(corporate)にして
#       「会社に頼む」ための1枚(/for-company)へ。同じカードに、法人プランの申し込み(/apply。これも corporate)を枠線で置く
#     - 文は「現場で役に立ったなら、会社に頼んで法人プランで使い続ける」。試用中に足した現場・ログインできる人・
#       CSV・トラブル報告がそのまま使えることを添える
#     - 下に「このまま無料で使う」(2026-12-08 から、個人プランの案内とボタンは出さない)
#     - 試用中の1日・1現場の出勤の最大人数(trial_max_attendance)は、何人だったかを出すだけにする
#       (前は、この人数で法人・個人・無料のどれをオレンジにするかを決めていた。個人プランへ誘う文は出さない)
# - corporate(法人): 1事業所(支社・営業所ごと)に1契約。月 CORPORATE_MONTHLY_PRICE_YEN 円、
#   年払いは CORPORATE_YEARLY_PRICE_YEN 円。現場・出勤人数・管理者すべて上限なし。
#   カードか請求書で払う。申し込みはメールで受け、運営者が Stripe から請求書を送り、
#   rake の organizations:corporate で手で切り替える。契約の管理も手作業なので、
#   subscription_status に関係なく上限なしにする。
#   切り替えるとき、個人プランのカードの定期支払い(Stripe。個人プランの price のものだけ)を
#   「期間の終わりに解約」にして、法人の料金と二重に請求しない(PersonalSubscriptionStopper の先頭)。
#   この会社のものなのに別の price が混ざっているもの・incomplete や paused のものは止めずに注意を出し、
#   運営者が Stripe で確かめる。
#   そのあと届く解約予定・解約の Webhook は状態を写すだけで、法人の会社にはお知らせのメールを送らない。
#   法人の会社には、お支払いの管理(Stripe のカスタマーポータル)を出さず、開かせない(BillingController#portal)。
#   契約・請求書・解約の連絡はメールで受ける(止めた個人プランの定期支払いの解約を取り消されないため)
#   個人プランから年払いに切り替えると、初年度は CORPORATE_SWITCH_DISCOUNT_YEN 円引き(2026-12-08 から紹介ページ・
#   /for-company・特商法の表記には出さず、支払い中の会社の画面・申し込みにだけ出す)。
#   対象は、申し込みに書かれたアカウントの会社が personal で、実際に支払い中
#   (subscription_status が active か past_due)のときだけ。お試し中・無料プランの人は対象外。
#   判定は CorporateApplication#switch_discount? で、運営者が確かめてから案内する
# - complimentary: サービスの持ち主など。すべて上限なし・支払いなし
#
# 期間限定で全部のプランに出している機能(あとで有料プランだけにする予定):
# - 休憩が少なめの人(RestHistory。直近5回の出勤の休憩の差と、負担度の高い配置場所のコマ数)。
#   法人が10事業所に届いたら、有料(個人の支払い中・法人・お試し中)だけにする(2026-11-20 作り手の決め)。
#   画面には「今は全部のプランで使えます（期間限定）」とだけ出し、日付や条件は出さない。
#   切り替える前に、無料プランの会社へメールとお知らせで前もって知らせる(例: 1か月前)
#
# 見本(登録なしで触れるお試し。くわしい決まりは DemoSite の先頭):
# - demo_expires_at が入っている会社(demo?)。紹介ページのボタンから、訪問者ごとに1つ作り、
#   DEMO_HOURS 時間で消す(DestroyExpiredDemosJob)。プランは personal のまま、trial_ends_at は空にする
#   (/numbers の申し込みの数・試用中の案内メールは trial_ends_at で選ぶので、見本は入らない)
# - 見本の帯の「この続きから使う」で、その見本の会社をそのまま本物の個人の会社にして試用を始められる
#   (DemoSwitch の先頭)。demo_expires_at を空にするので、そのときから demo? でなくなり、見本の制限は外れる
# - 出勤の人数の上限は付けない(attendance_limit が nil)。無料プランの扱いにもしない(free_tier? が false)。
#   現場1つ・ログインできる人1人・CSV なし・トラブル報告なしは、お試しのあとの個人プランと同じ
# - 使える画面は ApplicationController の DEMO_ALLOWED_ACTIONS だけ(支払い・会社の設定・メールなどは止める)
#
# 時間割の記録(「記録」の画面)を見られる期間(record_view_days。今日を含めて数える):
# - 無料プラン: 直近 RECORD_VIEW_DAYS_FREE 日(今日と前の6日)
# - 個人プラン(支払い中): 直近 RECORD_VIEW_DAYS_PERSONAL 日(1年。今日と前の364日)
# - 法人・complimentary・お試し中: 期間の制限なし
# 記録そのものは消さない。期間の外は見せないだけなので、支払えばまた見られる。
# 書き写す時刻などの決まりは ScheduleRecordDay の先頭に書いている
#
# CSV の書き出し(「記録」の画面。会社への日報・給与担当への出勤の一覧に使う):
# - 法人・complimentary・お試し中だけ(csv_export?)。お試しのあとの個人プランは、支払い中・無料のどちらでも書き出せない
#   (画面にはボタンの代わりに案内を出し、URL を直接開いてもサーバー側で止める)
# - 書き出すのは今の現場の分だけ。1回に選べる期間は最長 CSV_EXPORT_MAX_DAYS 日(今日まで)。
#   中身の決まりは RecordCsv の先頭に書いている。名簿から消したスタッフ(退職)の出勤も
#   出勤の一覧に出る(WorkHistory の先頭)
#
# トラブル報告(現場で起きたことを、会社と現場が同じページで共有する。上の帯の「記録」の中のタブ):
# - 法人・complimentary・お試し中だけ(trouble_reports?)。お試しのあとの個人プランは、支払い中・無料のどちらでも使えない
#   (帯の項目を押すと、法人プランの案内だけを出す。URL を直接開いても、サーバー側で止める)
# - くわしい決まりは TroubleReport の先頭に書いている
#
# 試用中の案内メール(個人プランだけ。TrialMailer・SendTrialMailsJob):
# - 申し込んだまま使わずに終わる人を減らし、試用のあとに支払う人を増やすため、試用中と試用の直後に
#   送る。2日目(まだ時間割を作っていない会社に、最初の3手順)・6日目(便利な使い方を3つ)・
#   10日目(アンケートの案内)・13日目(アンケートの期限の前日)・試用の終わりの数日前(試用のあとの扱い)・
#   試用の終わった翌日(無料プランになったお知らせ)。1社に届くのは多くても6通
# - 送るのは個人プランで、試用の終わる日(trial_ends_at)があり、支払いを登録していない会社
#   (billing_registered? が false)の、メールアドレスの確認が済んだ管理者。法人・complimentary・
#   支払いを登録した会社・rake で作った会社(trial_ends_at が無い)には送らない
# - 毎朝9時(日本時間)に送る。同じ案内は1つの会社に1回だけ(送った記録は trial_mail_deliveries)
# - どのメールからも、ログインせずに案内を止められる(User#trial_mails_stopped_at)。
#   止めても、パスワード・お支払いのメールは届く
# - 金額・人数はこのクラスの定数から出す(文面に直書きしない)。日付の決まりは TrialMailDelivery の先頭
class Organization < ApplicationRecord
  TRIAL_DAYS = 14
  # アンケートに答えると延びる日数(合計 TRIAL_DAYS + TRIAL_EXTENSION_DAYS 日)
  TRIAL_EXTENSION_DAYS = 14
  # アンケートを出し始める日(申し込んだ日が1日目。Feedback の先頭)
  SURVEY_FROM_DAY = 10
  # 選ぶ画面を全面で出すのは、試用の終わりからこの日数のうち(それより後に初めて開いた会社には出さない)
  PLAN_CHOICE_DAYS = 30
  # 選ぶ画面を出したあと、上の帯に「プランを選ぶ」を出す日数
  PLAN_CHOICE_BANNER_DAYS = 7
  # 試用のあとに選ぶプラン(選ぶ画面)。個人(personal)は 2026-12-08 に新規受付を終えたので選べない
  PLAN_CHOICES = %w[corporate free].freeze
  FREE_ATTENDANCE_LIMIT = 10
  PERSONAL_ATTENDANCE_LIMIT = 20
  MONTHLY_PRICE_YEN = 500
  PERSONAL_SITE_LIMIT = 1
  PERSONAL_USER_LIMIT = 1
  CORPORATE_MONTHLY_PRICE_YEN = 9800
  CORPORATE_YEARLY_PRICE_YEN = 98_000
  CORPORATE_SWITCH_DISCOUNT_YEN = 9800
  RECORD_VIEW_DAYS_FREE = 7
  RECORD_VIEW_DAYS_PERSONAL = 365
  CSV_EXPORT_MAX_DAYS = 366
  # 見本(demo?)が消えるまでの時間
  DEMO_HOURS = 6
  # お試し中に支払いを登録したとき、お試しの終わりまで請求を遅らせられるのは、終わりまでこれより長く
  # 残っているときだけ(Stripe は無料期間の終わりを48時間以上先にしか指定できないので、1時間の余裕を足す)。
  # 支払いの画面(BillingController#checkout_params)と、25日目の案内メールの期日で同じ値を使う
  TRIAL_CHARGE_DEFER_MIN = 49.hours
  # 支払いが済んでいるとみなす Stripe の状態(past_due は支払いの再試行中の猶予)
  PAID_STATUSES = %w[active trialing past_due].freeze

  # 会社を消すとき:
  # - 会社ごと・現場ごとのデータは既定で今の会社・現場(Current)に絞られる(OrganizationScoped・SiteScoped)。
  #   消している間は今の現場を外し、各データの関連(この会社・この現場の ID)だけで探して消す
  #   (画面から別の会社・現場を開いたまま呼んでも、消し残し・別の会社の行に触れることが無いように)
  # - スタッフの名簿・資格は、has_many で持たない。has_many に unscope(where: :organization_id) を付けると、
  #   この会社の分という条件まで外れ、全部の会社の分になってしまうため。会社の ID で探し、1件ずつ destroy して
  #   出勤の記録・現場への配属・時間割のコマ・資格の付け外しなど、それぞれの dependent も消す
  # - 順番: スタッフ → 資格 → 現場(スタッフ・資格への参照を先に消してから、現場の配置場所などを消す)
  around_destroy :destroy_without_tenant_scope
  before_destroy :destroy_roster
  has_many :sites, dependent: :destroy
  has_many :users, dependent: :destroy
  has_many :trial_mail_deliveries, dependent: :delete_all
  # 使っている人の声(Feedback の先頭)。会社の ID で直接消す
  before_destroy { Feedback.unscoped.where(organization_id: id).delete_all }

  enum :plan, { personal: "personal", corporate: "corporate", complimentary: "complimentary" }, validate: true

  # 運営者が「テスト」の印を付けた会社(test_marked。運営者の申し込みの一覧で付け外しする)。
  # 自分で試した申し込みが数字の画面(Funnel)の数に混ざらないように、Funnel はこの印の無い会社だけを数える
  scope :not_test, -> { where(test_marked: false) }

  # 見本の会社(DemoSite の先頭)
  scope :demos, -> { where.not(demo_expires_at: nil) }
  scope :without_demos, -> { where(demo_expires_at: nil) }

  validates :name, presence: true
  # 申し込みのあと、現場の登録(SiteSetupsController)が済むまでの会社名(Signup の先頭)
  UNNAMED = "（現場の登録前）".freeze

  # 申し込みのときの仮の会社名を、最初に作った現場の名前にそろえる(現場の登録・会社の設定のどちらで作っても)
  def name_after_first_site!(site)
    update!(name: site.name) if name == UNNAMED
  end

  def self.start_personal_trial(name:, now: Time.current)
    new(name:, plan: "personal", **trial_attributes(now))
  end

  # 試用を now から始めるときの値(申し込み〔Signup〕と、見本からの切り替え〔DemoSwitch〕で同じ決め方にする)
  def self.trial_attributes(now = Time.current)
    { trial_started_at: now, trial_ends_at: trial_end_for(now.to_date, TRIAL_DAYS) }
  end

  # 試用の長さの言い方(14日 → 「2週間」。7で割り切れなければ「◯日間」)。紹介ページ・規約・メールで使う
  def self.period_label(days) = (days % 7).zero? ? "#{days / 7}週間" : "#{days}日間"

  # 試用の長さ(「2週間」)・延びる長さ(「2週間」)・延ばしたときの合計(「4週間」)
  def self.trial_label = period_label(TRIAL_DAYS)
  def self.extension_label = period_label(TRIAL_EXTENSION_DAYS)
  def self.extended_total_label = period_label(TRIAL_DAYS + TRIAL_EXTENSION_DAYS)

  # 申し込んだ日(signup_date)から数えて days 日目の終わり(日本時間の 23:59:59)
  def self.trial_end_for(signup_date, days) = (signup_date + (days - 1)).in_time_zone.change(hour: 23, min: 59, sec: 59)

  def in_trial? = personal? && trial_ends_at.present? && trial_ends_at.future?

  # 申し込んだ日(日本時間の日付)。trial_ends_at の無い会社(rake で作った会社・見本)は nil。
  # trial_started_at が空の行は、試用の終わる日を TRIAL_DAYS 日目とみなして逆算する(終わる日の TRIAL_DAYS - 1 日前)
  def signup_date
    return if trial_ends_at.nil?
    return trial_started_at.to_date if trial_started_at

    trial_ends_at.to_date - (TRIAL_DAYS - 1)
  end

  # 延ばす前の試用の終わり(Stripe に最初に渡した試用の終わり。StripeTrialExtensionJob)
  def original_trial_ends_at
    date = signup_date
    date && self.class.trial_end_for(date, TRIAL_DAYS)
  end

  # 申し込んだ日を1日目として、今日が何日目か。申し込んだ日が無ければ nil
  def signup_day_number(today = Date.current)
    date = signup_date
    date && (today - date).to_i + 1
  end

  # アンケートに答えて延ばしたときの、試用の終わり
  def extended_trial_ends_at
    date = signup_date
    date && self.class.trial_end_for(date, TRIAL_DAYS + TRIAL_EXTENSION_DAYS)
  end

  def trial_extended? = trial_extended_at.present?

  # 今アンケートに答えれば、試用を延ばせるか(1社1回・試用中だけ・延ばした先が今の終わりより後)
  def trial_extendable?
    personal? && !demo? && in_trial? && !trial_extended? && extended_trial_ends_at.present? &&
      extended_trial_ends_at > trial_ends_at
  end

  # 試用を延ばす(アンケートに答えたとき。Feedback の先頭)。延ばせたら true。
  # 会社の行をロックしてから確かめるので、同時に呼ばれても延ばすのは1回だけ。
  # Stripe の試用の終わりをずらすのは、呼んだ側がこの処理の確定のあとに StripeTrialExtensionJob で行う
  def extend_trial!(now: Time.current)
    extended = false
    with_lock do
      if trial_extendable?
        update!(trial_ends_at: extended_trial_ends_at, trial_extended_at: now)
        extended = true
      end
    end
    extended
  end

  # 登録なしで触れる見本の会社か(DemoSite の先頭)
  def demo? = demo_expires_at.present?
  def demo_expired?(now = Time.current) = demo? && demo_expires_at <= now
  def paid? = PAID_STATUSES.include?(subscription_status)

  # 現場・人数・管理者のどれにも上限が無い(法人・complimentary)
  def unlimited? = corporate? || complimentary?

  # 個人プランで月額を払っている(お試しが終わる前に登録した人も含む)
  def personal_paid? = personal? && paid?

  # 支払いを登録した(Stripe の申し込みがある・支払い中)。試用中の案内メールを送らない目印。
  # 登録したあとに解約した会社にも「支払いの登録を」の案内は送らない
  def billing_registered? = paid? || stripe_subscription_id.present?

  # どれかの現場で、時間割を1回でも作ったか(時間割のコマか、記録が残っている)。
  # ジョブ(現場が決まっていない)からも呼ぶので、現場の絞り込みを外して会社の現場で数える
  # 会社を作った日時より前の行は数えない(見本から切り替えた会社〔DemoSwitch。作った日時は切り替えた日時〕で、
  # 見本が入れておいた・見本のうちに作った時間割を数えないため)
  def schedule_made?
    site_ids = Site.unscoped.where(organization_id: id).select(:id)
    ScheduleSlot.unscoped.where(rotation_group_id: RotationGroup.unscoped.where(site_id: site_ids).select(:id))
                .where(created_at: created_at..).exists? ||
      ScheduleRecord.unscoped.where(site_id: site_ids).where(created_at: created_at..).exists?
  end

  # 期間の終わりに解約する手続きが済んでいて、まだ終わる日が来ていない
  def cancel_scheduled? = cancel_at_period_end? && paid?

  # 解約予定のとき、使える最後の日時
  def cancel_effective_at = cancel_at || current_period_end

  # 無料プラン(個人のお試しが終わって支払いが無い)
  # 見本(demo?)は無料プランにしない(上限の案内・無料プランの帯を出さない)
  def free_tier? = personal? && !demo? && !in_trial? && !paid?

  # 1日・1現場に出勤にできる人数。上限が無ければ nil。
  # お試し中は、支払いを先に登録していても上限なしのまま。見本(demo?)も上限なし
  def attendance_limit
    return nil if unlimited? || in_trial? || demo?

    paid? ? PERSONAL_ATTENDANCE_LIMIT : FREE_ATTENDANCE_LIMIT
  end

  # 時間割の記録を何日前まで見られるか。制限が無ければ nil
  def record_view_days
    return nil if corporate_features?

    free_tier? ? RECORD_VIEW_DAYS_FREE : RECORD_VIEW_DAYS_PERSONAL
  end

  # 記録を見られる一番古い日(今日を含めて record_view_days 日)。制限が無ければ nil
  def record_viewable_since(today = Date.current)
    days = record_view_days
    days && today - (days - 1)
  end

  def record_viewable?(date, today = Date.current)
    since = record_viewable_since(today)
    since.nil? || date >= since
  end

  # 法人プランと同じ機能を使えるか(法人・complimentary・お試し中)
  def corporate_features? = unlimited? || in_trial?

  # 時間割の記録・出勤の一覧を CSV で書き出せるか(法人・complimentary・お試し中)
  def csv_export? = corporate_features?

  # トラブル報告を使えるか(法人・complimentary・お試し中)
  def trouble_reports? = corporate_features?

  # 今(at)支払いを登録すると、最初の請求をお試しの終わりまで遅らせられるか
  def defers_first_charge?(at = Time.current)
    in_trial? && trial_ends_at > at + TRIAL_CHARGE_DEFER_MIN
  end

  # その日のうちならいつ登録しても、最初の請求がお試しの終わりまで遅れる最後の日(日本時間の日付)。
  # 境目(trial_ends_at - TRIAL_CHARGE_DEFER_MIN)の日は、時刻によって遅れないので含めない
  def charge_deferred_signup_last_date
    return unless personal? && trial_ends_at.present?

    (trial_ends_at - TRIAL_CHARGE_DEFER_MIN).to_date - 1
  end

  def trial_days_left
    return 0 unless in_trial?

    ((trial_ends_at - Time.current) / 1.day).ceil
  end

  # お試しのあとの個人プラン(見本・rake で作った個人の会社も)。現場・ログインできる人を1つ・1人に絞る
  def personal_limits? = personal? && !in_trial?

  def site_limit = personal_limits? ? PERSONAL_SITE_LIMIT : nil
  def can_add_site? = site_limit.nil? || sites.count < site_limit

  # 使える現場。お試しのあとの個人プランは、いちばん先に作った現場だけ(先頭の決まり)
  def usable_sites
    return sites unless personal_limits?

    sites.where(id: sites.order(:created_at, :id).limit(PERSONAL_SITE_LIMIT).select(:id))
  end

  def site_usable?(site) = site.organization_id == id && usable_sites.exists?(site.id)

  # ログインできるユーザー(管理者・現場の責任者)の人数
  def user_limit = personal_limits? ? PERSONAL_USER_LIMIT : nil
  def can_add_user? = user_limit.nil? || users.count < user_limit

  # いちばん先に登録した管理者(個人プランで申し込んだ本人)。お試しのあとの個人プランで、ログインできる人
  def primary_admin_id = users.admin.order(:created_at, :id).pick(:id)

  # ログインできるか。お試しのあとの個人プランは、いちばん先に登録した管理者だけ(先頭の決まり)
  def user_usable?(user)
    return false unless user.organization_id == id
    return true unless personal_limits?

    user.id == primary_admin_id
  end

  # 試用中の、1日・1現場の出勤の最大人数(選ぶ画面に、何人だったかを出す)。人で数える
  def trial_max_attendance
    return 0 if signup_date.nil?

    WorkHistory.unscoped.where(site_id: Site.unscoped.where(organization_id: id).select(:id))
               .where(work_date: signup_date..trial_ends_at.to_date).where.not(staff_id: nil)
               .where(created_at: created_at..) # 見本から切り替えた会社の、見本の出勤は数えない(schedule_made? と同じ)
               .group(:site_id, :work_date).distinct.count(:staff_id).values.max.to_i # 2つの勤務に入る人も1人(SiteShift の先頭)
  end

  # 選ぶ画面を出せる相手か(試用が終わり、まだ選んでいない、支払いを登録していない個人プラン)。
  # 申し込んだ日時(trial_started_at)の無い会社(この決まりの前の試験の行など)には出さない
  def plan_choice_open?
    personal? && !demo? && trial_started_at.present? && trial_ends_at.present? && !in_trial? && plan_chosen_at.nil? &&
      !billing_registered?
  end

  # 選ぶ画面を全面で出すか(まだ1回も出しておらず、試用の終わりから PLAN_CHOICE_DAYS 日以内)
  def plan_choice_due?(now = Time.current)
    plan_choice_open? && plan_choice_shown_at.nil? && trial_ends_at > now - PLAN_CHOICE_DAYS.days
  end

  # 上の帯に「プランを選ぶ」を出すか(選ぶ画面を出してから PLAN_CHOICE_BANNER_DAYS 日)
  def plan_choice_banner?(now = Time.current)
    plan_choice_open? && plan_choice_shown_at.present? && plan_choice_shown_at > now - PLAN_CHOICE_BANNER_DAYS.days
  end

  private

  def destroy_without_tenant_scope(&)
    Current.set(site: nil, site_shift: nil, tenant_required: nil, &)
  end

  def destroy_roster
    Staff.unscoped.where(organization_id: id).find_each(&:destroy!)
    Qualification.unscoped.where(organization_id: id).find_each(&:destroy!)
  end
end
