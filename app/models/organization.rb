# 契約・支払いの単位になる会社。現場・ユーザー・スタッフの名簿・資格を持つ
#
# プラン(1日の出勤人数は1現場あたり):
# - personal(個人): 個人で申し込んだ人。現場は PERSONAL_SITE_LIMIT つ、ログインする
#   管理者は PERSONAL_USER_LIMIT 人まで(お試し中も同じ)。
#   - 最初の TRIAL_DAYS 日はお試し。出勤人数の上限なし
#   - お試しのあと、支払いが無ければ無料プラン。1日の出勤 FREE_ATTENDANCE_LIMIT 人まで
#   - 月 MONTHLY_PRICE_YEN 円を払えば、1日の出勤 PERSONAL_ATTENDANCE_LIMIT 人まで
#     (カード払い。Stripe Checkout で申し込む)
#   - 解約予定: Stripe のカスタマーポータルで「期間の終わりに解約」すると、cancel_at_period_end を
#     立て、終わる日を cancel_at に入れる(Stripe の cancel_at が無ければ current_period_end)。
#     終わる日までは今まで通り使える(お試し中ならお試しのまま、支払い中なら個人プランのまま。
#     paid?・in_trial? の判定は変えない)。終わる日に Stripe から解約(customer.subscription.deleted)
#     が届き、subscription_status が canceled になれば無料プランになる。
#     解約予定になったとき・取り消したときは、会社の管理者全員にお知らせのメールを送る
#     (StripeSubscriptionSync で、保存済みの値と Stripe の最新の値が変わったときだけ)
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
#   個人プランから年払いに切り替えると、初年度は CORPORATE_SWITCH_DISCOUNT_YEN 円引き。
#   対象は、申し込みに書かれたアカウントの会社が personal で、実際に支払い中
#   (subscription_status が active か past_due)のときだけ。お試し中・無料プランの人は対象外。
#   判定は CorporateApplication#switch_discount? で、運営者が確かめてから案内する
# - complimentary: サービスの持ち主など。すべて上限なし・支払いなし
#
# 見本(登録なしで触れるお試し。くわしい決まりは DemoSite の先頭):
# - demo_expires_at が入っている会社(demo?)。紹介ページのボタンから、訪問者ごとに1つ作り、
#   DEMO_HOURS 時間で消す(DestroyExpiredDemosJob)。プランは personal のまま、trial_ends_at は空にする
#   (/numbers の申し込みの数・試用中の案内メールは trial_ends_at で選ぶので、見本は入らない)
# - 出勤の人数の上限は付けない(attendance_limit が nil)。無料プランの扱いにもしない(free_tier? が false)。
#   現場1つ・ログインできる人1人・CSV なし・トラブル報告なしは個人プランと同じ
# - 使える画面は ApplicationController の DEMO_ALLOWED_ACTIONS だけ(支払い・会社の設定・メールなどは止める)
#
# 時間割の記録(「記録」の画面)を見られる期間(record_view_days。今日を含めて数える):
# - 無料プラン: 直近 RECORD_VIEW_DAYS_FREE 日(今日と前の6日)
# - 個人プラン(支払い中)・お試し中: 直近 RECORD_VIEW_DAYS_PERSONAL 日(1年。今日と前の364日)
# - 法人・complimentary: 期間の制限なし
# 記録そのものは消さない。期間の外は見せないだけなので、支払えばまた見られる。
# 書き写す時刻などの決まりは ScheduleRecordDay の先頭に書いている
#
# CSV の書き出し(「記録」の画面。会社への日報・給与担当への出勤の一覧に使う):
# - 法人・complimentary だけ(csv_export?)。個人プランはお試し中・支払い中・無料のどれでも書き出せない
#   (画面にはボタンの代わりに案内を出し、URL を直接開いてもサーバー側で止める)
# - 書き出すのは今の現場の分だけ。1回に選べる期間は最長 CSV_EXPORT_MAX_DAYS 日(今日まで)。
#   中身の決まりは RecordCsv の先頭に書いている。名簿から消したスタッフ(退職)の出勤も
#   出勤の一覧に出る(WorkHistory の先頭)
#
# トラブル報告(現場で起きたことを、会社と現場が同じページで共有する。上の帯の「トラブル報告」):
# - 法人・complimentary だけ(trouble_reports?)。個人プランはお試し中・支払い中・無料のどれでも使えない
#   (帯の項目を押すと、法人プランの案内だけを出す。URL を直接開いても、サーバー側で止める)
# - くわしい決まりは TroubleReport の先頭に書いている
#
# 試用中の案内メール(個人プランだけ。TrialMailer・SendTrialMailsJob):
# - 申し込んだまま使わずに終わる人を減らし、試用のあとに支払う人を増やすため、試用中と試用の直後に
#   4通まで送る。2日目(まだ時間割を作っていない会社に、最初の3手順)・7日目(便利な使い方を3つ)・
#   25日目(試用の残り5日と、試用のあとの扱い)・31日目(無料プランになったお知らせ)
# - 送るのは個人プランで、試用の終わる日(trial_ends_at)があり、支払いを登録していない会社
#   (billing_registered? が false)の、メールアドレスの確認が済んだ管理者。法人・complimentary・
#   支払いを登録した会社・rake で作った会社(trial_ends_at が無い)には送らない
# - 毎朝9時(日本時間)に送る。同じ案内は1つの会社に1回だけ(送った記録は trial_mail_deliveries)
# - どのメールからも、ログインせずに案内を止められる(User#trial_mails_stopped_at)。
#   止めても、パスワード・お支払いのメールは届く
# - 金額・人数はこのクラスの定数から出す(文面に直書きしない)。日付の決まりは TrialMailDelivery の先頭
class Organization < ApplicationRecord
  TRIAL_DAYS = 30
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

  # 見本の会社(DemoSite の先頭)
  scope :demos, -> { where.not(demo_expires_at: nil) }
  scope :without_demos, -> { where(demo_expires_at: nil) }

  validates :name, presence: true

  def self.start_personal_trial(name:)
    new(name:, plan: "personal", trial_ends_at: TRIAL_DAYS.days.from_now)
  end

  def in_trial? = personal? && trial_ends_at.present? && trial_ends_at.future?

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
  def schedule_made?
    site_ids = Site.unscoped.where(organization_id: id).select(:id)
    ScheduleSlot.unscoped.where(rotation_group_id: RotationGroup.unscoped.where(site_id: site_ids).select(:id)).exists? ||
      ScheduleRecord.unscoped.where(site_id: site_ids).exists?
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
    return nil if unlimited?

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

  # 時間割の記録・出勤の一覧を CSV で書き出せるか(法人・complimentary だけ)
  def csv_export? = unlimited?

  # トラブル報告を使えるか(法人・complimentary だけ)
  def trouble_reports? = unlimited?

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

  def site_limit = personal? ? PERSONAL_SITE_LIMIT : nil
  def can_add_site? = site_limit.nil? || sites.count < site_limit

  # ログインできるユーザー(管理者・現場の責任者)の人数
  def user_limit = personal? ? PERSONAL_USER_LIMIT : nil
  def can_add_user? = user_limit.nil? || users.count < user_limit

  private

  def destroy_without_tenant_scope(&)
    Current.set(site: nil, tenant_required: nil, &)
  end

  def destroy_roster
    Staff.unscoped.where(organization_id: id).find_each(&:destroy!)
    Qualification.unscoped.where(organization_id: id).find_each(&:destroy!)
  end
end
