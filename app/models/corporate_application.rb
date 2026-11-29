# 法人プランの申し込み(/apply)。ログインしなくても送れる。
# 運営者はこれを見て連絡し、Stripe から請求書を送り、rake の organizations:corporate で切り替える。
# どの会社(organization)にも属さない、運営者向けの受付記録。
# 運営者が試しに送った分は「テスト」の印(test_marked)を付け、数字の画面(Funnel)の数から外す
class CorporateApplication < ApplicationRecord
  BILLING_CYCLES = { "monthly" => "月払い", "yearly" => "年払い" }.freeze
  PAYMENT_METHODS = { "card" => "カード", "invoice" => "請求書" }.freeze
  INDUSTRIES = %w[警備 イベント 物流・倉庫 製造 介護・医療 その他].freeze

  enum :billing_cycle, BILLING_CYCLES.keys.index_by(&:itself), validate: true
  enum :payment_method, PAYMENT_METHODS.keys.index_by(&:itself), prefix: :pay_by, validate: true

  # 個人プランの「支払い中」とみなす Stripe の状態(値引きの条件)
  DISCOUNT_STATUSES = %w[active past_due].freeze

  # ボット避けの見えない入力欄。自動入力されにくい名前にしてある。
  # 人には見えないので、何か入っていたらボットとみなす
  attribute :hp_check, :string

  # 1行の項目は、貼り付けで入った改行や余計な空白を除く
  normalizes :company_name, :office_name, :contact_name, :phone, :daily_attendance, with: ->(value) { value.squish }
  normalizes :email_address, :current_account_email, with: ->(email) { email.squish.downcase }

  validates :company_name, :office_name, :contact_name, presence: { message: "を入れてください" }, length: { maximum: 100 }
  validates :email_address, presence: { message: "を入れてください" },
    format: { with: URI::MailTo::EMAIL_REGEXP, message: "の形が正しくありません", allow_blank: true }
  validates :current_account_email, format: { with: URI::MailTo::EMAIL_REGEXP, message: "の形が正しくありません" }, allow_blank: true
  validates :industry, inclusion: { in: INDUSTRIES }, allow_blank: true
  validates :phone, :daily_attendance, length: { maximum: 50 }
  validates :message, length: { maximum: 2000 }

  scope :not_test, -> { where(test_marked: false) }

  def self.human_attribute_name(attr, options = {})
    { "company_name" => "会社名", "office_name" => "事業所名", "contact_name" => "担当者名",
      "email_address" => "メールアドレス", "phone" => "電話番号", "billing_cycle" => "払い方",
      "payment_method" => "支払い方法", "industry" => "業種", "daily_attendance" => "1日の出勤人数の目安",
      "current_account_email" => "個人プランで使っているアカウントのメールアドレス", "message" => "ご質問・ご要望" }.fetch(attr.to_s) { super }
  end

  def bot? = hp_check.present?

  def billing_cycle_label = BILLING_CYCLES[billing_cycle]
  def payment_method_label = PAYMENT_METHODS[payment_method]

  # 初年度 CORPORATE_SWITCH_DISCOUNT_YEN 円引きの対象か。年払いで、書かれたアドレスの
  # アカウントの会社が個人プランを実際に払っている(active・past_due)ときだけ
  def switch_discount?
    organization = current_organization
    yearly? && organization.present? && organization.personal? && DISCOUNT_STATUSES.include?(organization.subscription_status)
  end

  # 書かれたアドレスで個人プランを使っている会社(運営者が切り替えるときに見る)
  def current_organization
    return nil if current_account_email.blank?

    User.find_by(email_address: current_account_email)&.organization
  end
end
