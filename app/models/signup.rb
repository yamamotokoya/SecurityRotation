# 個人での申し込み(/signup)の入力。会社・現場・管理者のユーザーをまとめて作り、
# 試用(Organization::TRIAL_DAYS 日。延長の決まりは Organization の先頭)を付ける。
# 現場は作らない。申し込みのあと「現場の登録」(SiteSetupsController)で、現場名と始業・終業を決めてから作る
# (2026-11-28 作り手の声。申し込みの入力を減らし、最初に現場の時間を決めてもらう)。
# 会社名は、それまで Organization::UNNAMED にしておき、現場の登録で現場名と同じにする(あとで会社の設定で変えられる)。
class Signup
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :email_address, :string
  attribute :password, :string
  attribute :terms_agreed, :boolean
  # 申し込みの来た元。見本(DemoSite の先頭)の帯の「申し込む」から来たときだけ "demo"。
  # 会社の signup_source に残し、/numbers の「見本から申し込んだ」で数える
  attribute :source, :string
  # はじめて来たときの来た元とページ(FirstTouch の先頭)。入力欄ではなく、Cookie から申し込みの画面が入れる。
  # 会社の first_touch_source・first_touch_page・first_touch_content(動画ごとの印)に残し、運営者の申し込みの一覧に出す
  attribute :first_touch_source, :string
  attribute :first_touch_page, :string
  attribute :first_touch_content, :string
  # ボット避けの見えない入力欄。人には見えないので、何か入っていたらボットとみなす
  attribute :website, :string

  validates :email_address, presence: { message: "を入れてください" },
    format: { with: URI::MailTo::EMAIL_REGEXP, message: "の形が正しくありません", allow_blank: true }
  validates :password, length: { minimum: 8, maximum: 72, message: "は8文字以上にしてください" }
  validates :terms_agreed, acceptance: { message: "に同意してください" }
  validate :email_not_taken
  validate :email_not_demo_domain

  attr_reader :user

  def self.human_attribute_name(attr, options = {})
    { "email_address" => "メールアドレス", "password" => "パスワード",
      "terms_agreed" => "利用規約とプライバシーポリシー" }.fetch(attr.to_s) { super }
  end

  def bot? = website.present?

  def email_not_taken
    errors.add(:email_address, "はすでに登録されています。ログイン画面からログインしてください") if User.exists?(email_address: email_address.to_s.strip.downcase)
  end

  # 見本のログインのアドレス(DemoSite::EMAIL_DOMAIN。届かない決まりのドメインで、メールも捨てる)は使わせない
  def email_not_demo_domain
    errors.add(:email_address, "は使えません。ふだん使っているメールアドレスを入れてください") if DemoMailInterceptor.demo_address?(email_address.to_s.strip)
  end

  def save
    return false unless valid?

    ActiveRecord::Base.transaction do
      organization = Organization.start_personal_trial(name: Organization::UNNAMED)
      organization.signup_source = "demo" if source == "demo"
      organization.assign_attributes(first_touch_source:, first_touch_page:, first_touch_content:)
      organization.save!
      @user = organization.users.create!(email_address:, password:, role: "admin")
    end
    true
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
    errors.add(:base, "登録できませんでした。入力を確かめて、もう一度お試しください")
    false
  end
end
