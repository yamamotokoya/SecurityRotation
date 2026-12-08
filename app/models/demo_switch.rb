# 見本(DemoSite の先頭)から、そのまま自分の試用に切り替える(2026-12-08 作り手の決め)。
# 見本の帯の「この続きから使う」→ 切り替えの画面(DemoSwitchesController)で入れる値と、切り替えの処理。
#
# 見本で触った配置場所・ローテーションを入れ直さずに、そのまま自分の現場として使い始められるようにする
# (「分かった、でも一から入れ直すのは面倒」で止まらないように)。
#
# ■ 入れるもの
# - メールアドレス・パスワード・利用規約への同意・ロボット除けの見えない入力欄(website)。
#   検査は申し込み(Signup)と同じ(このクラスは Signup を受け継ぐ)
# - 現場名と始業・終業(見本の現場の値を初期値にする)。会社名も現場名にそろえる
#   (申し込みの Organization::UNNAMED → 現場名と同じ扱い。あとで会社の設定で変えられる)。
#   始業・終業を変えても、もう作ったローテーションの時刻は変えない(Site の先頭と同じ)
# - 「見本のスタッフと出勤の記録を消す」(clear_staff。最初は入)。
#   入: 架空の人に結びつくもの(スタッフ〔見本のうちに貼り付け・登録した人も含めて全員。資格の付け外し・配属・NGペアも〕・出勤の記録・時間割のコマ・
#       その日の配置と共有リンク〔WorkDay〕・時間割の記録・変更の記録・その日のメモ・スタッフからの報告・
#       トラブル報告)を消す。配置場所・ローテーション・資格・必要な人数・配置場所ごとの必要の日は残す。
#       NGペアはスタッフ2人の組なので、スタッフと一緒に消える(残せない)
#   切: 全部残す
#
# ■ 切り替えで起きること(1つのトランザクションの中)
# - 会社を lock してから、まだ見本(demo?)で、期限(demo_expires_at)より前かを確かめ直す
#   (DestroyExpiredDemosJob が同じ会社を消そうとしている・期限ちょうど・二重送信に備える。
#   DemoSite.destroy! も lock してから見本かを確かめ直すので、切り替えた会社は消さない)
#   - 期限を過ぎていた・もう消されていたら切り替えない(expired?。呼んだ側が見本を終えて、ふつうの申し込みへ案内する)
#   - もう見本でなければ何もしない(already_switched?。二重送信の2回目)
# - 会社: demo_expires_at を空に(demo? でなくなるので、DemoLimited の上限・DEMO_ALLOWED_ACTIONS の制限が外れる)、
#   試用を今日から始める(Organization.trial_attributes。申し込みと同じ決め方)、signup_source に SOURCE、
#   はじめて来たときの来た元(FirstTouch)を写す。
#   作った日時(created_at)は切り替えた日時にする(数字の画面〔Funnel〕・運営者の申し込みの一覧は、
#   created_at を申し込みの日時として数える・出すので)
# - ログインできる人(見本の1人): demo-…@demo.invalid のアドレスとパスワードを、入れたものに替える。
#   見本のときに止めていた、メールの確認の帯・はじめにやることの一覧・使っている人の声の欄・試用の案内メールを、
#   申し込んだ人と同じく出す(済みの印を空にする)。確認のメールとログインの cookie は呼んだ側で
# - 会社・現場をまたがないよう、消すものはこの会社の ID・この会社の現場の ID だけで探す
class DemoSwitch < Signup
  # 会社の signup_source に残す印。/numbers の「見本の続きから試用を始めた」で数える(Funnel の先頭)
  SOURCE = "demo_switch".freeze
  TIME_FORMAT = /\A([01]?\d|2[0-3]):[0-5]\d\z/

  attribute :site_name, :string
  attribute :start_time, :string
  attribute :end_time, :string
  attribute :clear_staff, :boolean, default: true

  # 見本でログインしている人(この人の会社を切り替える)
  attr_accessor :user

  validates :site_name, presence: { message: "を入れてください" }, length: { maximum: 100 }
  validates :start_time, :end_time, format: { with: TIME_FORMAT, message: "を「9:00」の形で入れてください" }

  def self.human_attribute_name(attr, options = {})
    { "site_name" => "現場名", "start_time" => "始業", "end_time" => "終業" }.fetch(attr.to_s) { super }
  end

  # 切り替えの画面の初期値(見本の現場の名前と始業・終業)
  def self.for(user)
    site = first_site(user.organization)
    new(user:, site_name: site&.name, start_time: site&.default_start_time&.strftime("%H:%M"),
        end_time: site&.default_end_time&.strftime("%H:%M"))
  end

  def self.first_site(organization) = Site.where(organization_id: organization.id).order(:created_at, :id).first

  # この見本の会社のスタッフの人数(見本で貼り付け・登録した人も含む。切り替えの画面に出す)
  def staff_count = Staff.unscoped.where(organization_id: user.organization_id).count

  def expired? = @expired == true
  def already_switched? = @already_switched == true

  def save(now: Time.current)
    return false unless valid?

    organization = user.organization
    ActiveRecord::Base.transaction do
      organization.lock!
      unless organization.demo?
        @already_switched = true
        raise ActiveRecord::Rollback
      end
      if organization.demo_expired?(now)
        @expired = true
        raise ActiveRecord::Rollback
      end

      Current.set(site: nil, tenant_required: nil) { clear_demo_people!(organization) } if clear_staff
      site = self.class.first_site(organization)
      site.update!(name: site_name, start_time:, end_time:)
      organization.update!(name: site_name, demo_expires_at: nil, created_at: now, signup_source: SOURCE,
                           **Organization.trial_attributes(now), **first_touch_attributes)
      user.update!(email_address:, password:, email_verified_at: nil, onboarding_dismissed_at: nil,
                   feedback_dismissed_at: nil, trial_mails_stopped_at: nil)
      @switched = true
    end
    @switched == true
  rescue ActiveRecord::RecordNotFound
    # 確かめたあと、lock の前に DestroyExpiredDemosJob が会社を消した(期限を過ぎたのと同じ扱い)
    @expired = true
    false
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
    errors.add(:base, "切り替えられませんでした。入力を確かめて、もう一度お試しください")
    false
  end

  private

  def first_touch_attributes
    { first_touch_source:, first_touch_page:, first_touch_content: }.compact_blank
  end

  # 架空の人に結びつくものを消す(先頭の決まり)。この会社の ID・この会社の現場の ID だけで探す
  def clear_demo_people!(organization)
    site_ids = Site.where(organization_id: organization.id).pluck(:id)
    # スタッフを消すと、出勤の記録・配属・時間割のコマ・名札・NGペア・資格の付け外しも消える(Staff の dependent)
    Staff.unscoped.where(organization_id: organization.id).find_each(&:destroy!)
    # 写真のファイルも消すので1件ずつ(コメントは報告と一緒に消える)
    TroubleReport.unscoped.where(site_id: site_ids).find_each(&:destroy!)
    [ WorkHistory, WorkDay, ScheduleRecord, ScheduleRecordDay, ScheduleChangeLog, DayNote, StaffReport ].each do |model|
      model.unscoped.where(site_id: site_ids).delete_all
    end
  end
end
