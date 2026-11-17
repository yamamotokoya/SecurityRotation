# 使っている人の声。個人プランで使っている班長に「ローテポンを使ってみて、どうですか」と聞き、一言を受け取る。
# 改善の材料と、紹介ページに載せる「使っている人の声」(ROADMAP 2-8)の元にする。営業はせず、
# 返事をくれた人のうち「くわしく聞かせてもらってもよい」にチェックした人にだけ、運営者がメールでくわしく聞く。
#
# ■ 欄を出す相手(Feedback.prompt_for?)
# - 個人プランの会社の管理者(role admin)。お試し中・支払い中・無料プランのどれでも出す
#   (無料プランのまま払わない人の声こそ聞きたいため)
# - 申し込んだ日(試用の終わる日時 trial_ends_at の TRIAL_DAYS 日前。TrialMailDelivery と同じ数え方)を
#   1日目として、PROMPT_FROM_DAY 日目から。7日目の案内メール(TrialMailer#tips)と同じ日から出す
# - まだ一言を送っていない人・欄を「閉じる」で閉じていない人(users.feedback_dismissed_at)だけ
# - 出さない: 法人・complimentary(運営者と直接やりとりがある)、trial_ends_at の無い会社(rake で作った会社など)、
#   現場の責任者(manager)
#
# ■ 出す場所
# - 配置の画面(RotationsController#show)と時間割の画面(RotationGroupsController#board)の、いちばん下。
#   作業の邪魔にならないよう、上には出さない。印刷には出さない
#
# ■ 送る(FeedbacksController#create)
# - ログインした、欄を出す相手の人だけ(サーバー側でも prompt_for? で確かめる)。1人1回だけ(user_id は一意)
# - 一言(body)は BODY_MAX 字まで。くわしく聞かせてもらってもよいか(contact_ok)は任意のチェック。
#   紹介ページに載せてよいかは、ここでは聞かない(2-8 で本人に個別に許可を取る)
# - 送ったときのアドレス・状態(plan_status)・申し込みから何日目か(days_since_signup)を残す
# - 送ったら運営者にメール(FeedbackMailer)。返信の宛先(reply_to)が本人になるのは contact_ok のときだけ
#
# ■ 見る
# - 運営者だけの数字の画面(/numbers)に、新しい順で出す。お客さまの画面には、送った一言を出さない
# - 会社ごとのデータ(OrganizationScoped)。/numbers では会社をまたいで見るため unscoped で読む
class Feedback < ApplicationRecord
  include OrganizationScoped

  BODY_MAX = 500
  PROMPT_FROM_DAY = 7
  PLAN_STATUS_LABELS = { "trial" => "お試し中", "paid" => "個人プラン（支払い中）", "free" => "無料プラン" }.freeze

  belongs_to :user, optional: true

  validates :body, presence: true, length: { maximum: BODY_MAX }
  validates :email_address, presence: true
  validates :plan_status, inclusion: { in: PLAN_STATUS_LABELS.keys }

  # 申し込んだ日(日本時間の日付)。trial_ends_at の無い会社は nil
  def self.signup_date(organization)
    return if organization.trial_ends_at.nil?

    (organization.trial_ends_at - Organization::TRIAL_DAYS.days).to_date
  end

  # 申し込んだ日を1日目として、今日が何日目か
  def self.signup_day_number(organization, today: Date.current)
    date = signup_date(organization)
    date && (today - date).to_i + 1
  end

  def self.plan_status_of(organization)
    if organization.paid? then "paid"
    elsif organization.in_trial? then "trial"
    else "free"
    end
  end

  # 「使ってみてどうですか」の欄を、この人に出すか
  def self.prompt_for?(user, today: Date.current)
    return false unless user&.admin? && user.feedback_dismissed_at.nil?

    organization = user.organization
    return false unless organization.personal?

    day = signup_day_number(organization, today:)
    return false if day.nil? || day < PROMPT_FROM_DAY

    !unscoped.exists?(user_id: user.id)
  end

  def plan_status_label = PLAN_STATUS_LABELS[plan_status]
end
