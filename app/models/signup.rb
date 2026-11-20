# 個人での申し込み(/signup)の入力。会社・現場・管理者のユーザーをまとめて作り、
# 試用(Organization::TRIAL_DAYS 日。延長の決まりは Organization の先頭)を付ける。会社名は現場名と同じにしておき、あとで会社の設定で変えられる。
class Signup
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :email_address, :string
  attribute :password, :string
  attribute :site_name, :string
  attribute :terms_agreed, :boolean
  # 申し込みの来た元。見本(DemoSite の先頭)の帯の「申し込む」から来たときだけ "demo"。
  # 会社の signup_source に残し、/numbers の「見本から申し込んだ」で数える
  attribute :source, :string
  # ボット避けの見えない入力欄。人には見えないので、何か入っていたらボットとみなす
  attribute :website, :string

  validates :email_address, presence: { message: "を入れてください" },
    format: { with: URI::MailTo::EMAIL_REGEXP, message: "の形が正しくありません", allow_blank: true }
  validates :site_name, presence: { message: "を入れてください" }
  validates :password, length: { minimum: 8, maximum: 72, message: "は8文字以上にしてください" }
  validates :terms_agreed, acceptance: { message: "に同意してください" }
  validate :email_not_taken

  attr_reader :user

  def self.human_attribute_name(attr, options = {})
    { "email_address" => "メールアドレス", "password" => "パスワード", "site_name" => "現場名",
      "terms_agreed" => "利用規約とプライバシーポリシー" }.fetch(attr.to_s) { super }
  end

  def bot? = website.present?

  def email_not_taken
    errors.add(:email_address, "はすでに登録されています。ログイン画面からログインしてください") if User.exists?(email_address: email_address.to_s.strip.downcase)
  end

  def save
    return false unless valid?

    ActiveRecord::Base.transaction do
      organization = Organization.start_personal_trial(name: site_name.strip)
      organization.signup_source = "demo" if source == "demo"
      organization.save!
      organization.sites.create!(name: site_name.strip)
      @user = organization.users.create!(email_address:, password:, role: "admin")
    end
    true
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
    errors.add(:base, "登録できませんでした。入力を確かめて、もう一度お試しください")
    false
  end
end
