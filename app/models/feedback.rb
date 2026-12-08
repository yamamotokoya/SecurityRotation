# 試用のアンケート(使っている人の声)。個人プランで使っている班長に、選ぶ質問4つと一言を聞く。
# 試用中に答えた会社は、試用を2週間延ばす(Organization#extend_trial!。決まりは Organization の先頭)。
# 改善の材料と、紹介ページに載せる「使っている人の声」(ROADMAP 2-8)の元にする。営業はせず、
# 「くわしく聞かせてもらってもよい」にチェックした人にだけ、運営者がメールでくわしく聞く。
# (2-7 の「使ってみて、どうですか」の一言の欄を、このアンケートに作り替えた。前に届いた一言の行は、
#  選ぶ質問の答えが空のまま残っている)
#
# ■ 出す相手(Feedback.prompt_for?)
# - 個人プランの会社の管理者(role admin)。お試し中・支払い中・無料プランのどれでも出す
#   (無料プランのまま払わない人の声こそ聞きたいため。延ばせるのはお試し中に答えたときだけ)
# - 申し込んだ日(Organization#signup_date)を1日目として、Organization::SURVEY_FROM_DAY 日目から
# - まだ答えていない会社の人・欄を「閉じる」で閉じていない人(users.feedback_dismissed_at)だけ。
#   答えは1社1つ(個人プランの管理者は1人なので、実際は申し込んだ人が1回)
# - 出さない: 法人・complimentary(運営者と直接やりとりがある)、申し込んだ日の無い会社(rake で作った会社・見本)、
#   現場の責任者(manager)
#
# ■ 出す場所
# - アンケートの画面(FeedbacksController#new)。案内は2か所:
#   - 画面の上の帯(お試し中で、まだ延ばせる会社だけ。「答えると◯月◯日まで延びます」)
#   - 配置の画面・時間割の画面のいちばん下の欄(アンケートへのリンクと「閉じる」。印刷には出さない)
# - メールでの案内(10日目・13日目)は TrialMailDelivery の先頭。送信者の住所が入るまでは送らない
#
# ■ 答える(FeedbacksController#create)
# - ログインした、出す相手の人だけ(サーバー側でも prompt_for? で確かめる)
# - 選ぶ質問4つ(QUESTIONS)は必須。一言(body)は任意で BODY_MAX 字まで
# - 名前や会社名を出さずに紹介ページに載せてよいか(publish_ok)・くわしく聞かせてもらってもよいか(contact_ok)は
#   任意のチェック。載せるときも、現場の種類・人数と一言まで(名前・会社名・メールアドレスは載せない)
# - 送ったときのアドレス・状態(plan_status)・申し込みから何日目か(days_since_signup)・延ばしたか(trial_extended)を残す
# - 送ったら運営者にメール(FeedbackMailer)。返信の宛先(reply_to)が本人になるのは contact_ok のときだけ
#
# ■ 見る
# - 運営者だけの数字の画面(/numbers)に、答えの内訳と新しい順の一覧。お客さまの画面には、答えを出さない
# - 会社ごとのデータ(OrganizationScoped)。/numbers では会社をまたいで見るため unscoped で読む
class Feedback < ApplicationRecord
  include OrganizationScoped

  BODY_MAX = 500
  PLAN_STATUS_LABELS = { "trial" => "お試し中", "paid" => "個人プラン（支払い中）", "free" => "無料プラン" }.freeze

  # 選ぶ質問(順に問1〜問4)。答えの値 => 画面に出す言葉
  QUESTIONS = {
    time_saved: {
      label: "毎朝の配置と休憩回しを作る手間は、変わりましたか",
      choices: { "much_less" => "減った", "less" => "少し減った", "same" => "変わらない", "more" => "増えた",
                 "not_yet" => "まだ時間割を作っていない" }
    },
    daily_headcount: {
      label: "現場の1日の出勤は、何人ぐらいですか",
      choices: { "upto10" => "10人まで", "11_20" => "11〜20人", "21_30" => "21〜30人", "over30" => "31人以上" }
    },
    site_kind: {
      label: "どんな現場で使っていますか",
      choices: { "facility" => "常駐の施設警備（商業施設・病院など）", "event" => "イベント警備", "traffic" => "交通誘導",
                 "other_shift" => "警備以外の交代制の現場（駐車場・施設管理など）", "other" => "その他" }
    },
    next_plan: {
      label: "試用のあと、どうしたいですか",
      choices: { "free" => "無料プランで続ける", "corporate" => "会社に頼んで法人プランにする", "stop" => "使うのをやめる",
                 "undecided" => "まだ決めていない" },
      # 今は選べないが、前に届いた答えを数字の画面で言葉にするための選択肢(2026-12-08 に個人プランの新規受付を終了)
      retired_choices: { "personal" => "個人プラン（月#{Organization::MONTHLY_PRICE_YEN}円）にする（受付終了）" }
    }
  }.freeze

  belongs_to :user, optional: true

  def self.human_attribute_name(attr, options = {})
    QUESTIONS.dig(attr.to_sym, :label) || { "body" => "一言" }.fetch(attr.to_s) { super }
  end

  validates :body, length: { maximum: BODY_MAX }
  validates :email_address, presence: true
  validates :plan_status, inclusion: { in: PLAN_STATUS_LABELS.keys }
  QUESTIONS.each do |key, question|
    validates key, inclusion: { in: question[:choices].keys, message: "を選んでください" }, on: :create
  end

  # 申し込んだ日を1日目として、今日が何日目か(Organization#signup_day_number)
  def self.signup_day_number(organization, today: Date.current) = organization.signup_day_number(today)

  def self.plan_status_of(organization)
    if organization.paid? then "paid"
    elsif organization.in_trial? then "trial"
    else "free"
    end
  end

  # アンケートを、この人に出すか
  def self.prompt_for?(user, today: Date.current)
    return false unless user&.admin? && user.feedback_dismissed_at.nil?

    organization = user.organization
    return false unless organization.personal? && !organization.demo?

    day = organization.signup_day_number(today)
    return false if day.nil? || day < Organization::SURVEY_FROM_DAY

    !answered?(organization)
  end

  # この会社はもう答えたか(1社1つ)
  def self.answered?(organization) = unscoped.exists?(organization_id: organization.id)

  # 答えると試用が延びる案内を出すか(帯・メール。答えていない・延ばせる会社)
  def self.extension_offer_for?(user, today: Date.current)
    prompt_for?(user, today:) && user.organization.trial_extendable?
  end

  # 案内メール(10日目・13日目)を送る会社か。閉じていない管理者がいて、まだ答えておらず、延ばせる会社
  def self.extension_offer_for_organization?(organization)
    organization.trial_extendable? && !answered?(organization) &&
      organization.users.admin.where(feedback_dismissed_at: nil).exists?
  end

  def self.question_label(key) = QUESTIONS.fetch(key.to_sym)[:label]

  def plan_status_label = PLAN_STATUS_LABELS[plan_status]

  # 答えを言葉で(答えの無い問い=前の一言の欄の行は nil)
  def answer_label(key) = self.class.all_choices(key)[self[key]]

  # 今の選択肢と、前に届いた答えのための終わった選択肢(数字の画面・答えの言葉に使う。新しい答えでは選べない)
  def self.all_choices(key)
    question = QUESTIONS.fetch(key.to_sym)
    question[:choices].merge(question.fetch(:retired_choices, {}))
  end

  def survey_answered? = QUESTIONS.keys.any? { |key| self[key].present? }
end
