# 個人プランの試用中に送る案内メール(TrialMailer)と、送った記録。
# 申し込んだまま使わずに終わる人を減らし、試用のあとに支払う人を増やすための案内。営業はせず、メールと画面だけで案内する。
#
# ■ 送る日(日本時間の日付で数える。申し込んだ日(Organization#signup_date)を1日目とする。
#   試用の終わりは14日目の終わり、アンケートに答えて延ばした会社は28日目の終わり。Organization の先頭)
# - getting_started(2日目): 2〜5日目。まだ時間割を作っていない会社だけ
#   (どの現場にも時間割のコマ・記録が1つも無い)。最初の3手順(配置場所 → 出勤 → 自動配置して時間割)
# - tips(6日目): 6〜9日目。便利な使い方を3つ(スタッフへの共有リンク・現場のルール・スタッフからの報告)
# - survey_invite(10日目): 10〜12日目。アンケート(Feedback の先頭)の案内。答えると試用が延びること
# - survey_last_call(13日目): 13日目〜試用の終わる日。アンケートの期限(試用の終わり)の前日の案内
#   (10日目・13日目は、まだ答えておらず延ばせる会社で、案内を閉じていない管理者がいるときだけ。
#    Feedback.extension_offer_for_organization?)
# - trial_ending: 試用の終わる日の4日前〜試用が終わるまで(ただし13日目より前には送らない)。
#   試用のあとの扱い(無料・個人・法人。法人の機能が使えなくなること)。延ばした会社は24日目から。
#   延ばしていない会社で、13日目にアンケートの案内を送る会社には送らない(13日目の案内が試用の終わりも伝える)
# - trial_ended: 試用の終わる日の翌日〜7日後。無料プランになったお知らせと、プランを選ぶ画面への案内
# 毎朝9時(日本時間)に SendTrialMailsJob が送る相手を調べる(config/recurring.yml)。
# 期間を日付の幅で持つので、ジョブが動かなかった日があっても次の回で取り戻す。
# 幅は重ならないので、1回に1つの会社へ送るのは多くても1通。幅を過ぎた案内は送らない
# (例: 25日目の案内は試用が終わったら送らない。2日目の案内は7日目の案内の日になったら送らない)。
# 公開の前から試用中だった会社にも、今いる幅の案内から送る(過ぎた案内はさかのぼらない)
#
# ■ 送らない会社
# - 法人・complimentary(個人プランだけに送る)
# - 試用の終わる日(trial_ends_at)が無い会社(rake で作った会社など)
# - 支払いを登録した会社(Stripe の申し込みがある・支払い中。billing_registered?)。2・7日目も送らない
# - 試用の終わりの案内は試用中の会社だけ、試用が終わったお知らせは無料プランの会社(free_tier?)だけ
#
# ■ 送る相手
# - その会社の管理者(role admin)全員。個人プランは管理者1人(申し込んだ人)なので、実際は申し込んだ人に届く
# - メールアドレスの確認が済んだ人だけ。打ち間違いのアドレスに送り続けると、送信元の評判が落ちて
#   ほかのお客さまへのメール(パスワードの再設定など)も届きにくくなるため。確認が済んでいない人は、
#   その日は送らずに記録も残さないので、幅の中で確認が済めば次の回で届く
# - 案内を止めた人(User#trial_mails_stopped_at)には送らない
#
# ■ 二重に送らない
# - 会社と種類の組み合わせごとに1行の記録を残す(一意の索引)。記録が先に作れたときだけ送る。
#   ジョブが何度動いても、同時に2つ動いても、同じ案内は1つの会社に1回だけ
# - 送る相手が1人もいない日は記録を残さない(あとで確認が済んだ人に、幅の中なら届く)
# - 記録を先に残すので、送信に失敗したまま終わると二度と送られない。送信のジョブ(TrialMailDeliveryJob)は
#   失敗したら間隔をあけて5回までやり直す(案内メールだけ。ほかのメールの動きは変えない)
#
# ■ 文面の決まり(TrialMailer)
# - 試用の終わりの案内: 「◯月◯日までに登録すれば、料金がかかるのは試用が終わってから」の期日は
#   Organization#charge_deferred_signup_last_date(支払いの画面が請求を遅らせる境目
#   TRIAL_CHARGE_DEFER_MIN の前の日)。期日を過ぎた回はこの一文を出さない
# - 試用が終わったお知らせ: 上限を超えた日に止まるのは、自動配置と時間割を新しく作ること(すでにある時間割の見直しは止めない)
# - 送信者の住所(特定電子メール法)は config.x.sender_address(TrialMailer.sender_address)。空のあいだは出さない
# - 10日目・13日目(アンケートで試用が延びる案内)と、試用の終わり・試用が終わったお知らせ(個人プランの案内=広告を
#   含む)は、送信者の住所が入るまでは送らない(ADDRESS_REQUIRED_KINDS)。住所が入るまでは、アンケートの案内は画面だけ。
#   住所が無いあいだは送った記録も残さないので、住所を入れたあと、幅の中の会社には次の回から届く
#
# ■ 案内を止める(TrialMailStopsController)
# - どのメールにも「この案内メールを止める」のリンク(ログイン不要。署名つきのトークン)。開くと確認の画面、
#   押すと止める。止めると試用の案内メールはどれも届かない。パスワード・お支払いなどのメールは届く
# - 返信先は問い合わせ先(Rails.application.config.x.support_email)
class TrialMailDelivery < ApplicationRecord
  KINDS = %w[getting_started tips survey_invite survey_last_call trial_ending trial_ended].freeze
  # 送信者の住所が入るまで送らない案内(試用の延長・個人プランの案内を含むもの)
  ADDRESS_REQUIRED_KINDS = %w[survey_invite survey_last_call trial_ending trial_ended].freeze
  # 試用が終わったお知らせを、試用の終わる日から何日後まで送るか(過ぎたら古すぎるので送らない)
  TRIAL_ENDED_GRACE_DAYS = 7

  belongs_to :organization

  validates :kind, inclusion: { in: KINDS }

  # 今日送る案内の種類(送るものが無ければ nil)。送った記録・送る相手の有無は見ない
  def self.due_kind(organization, today: Date.current)
    return unless organization.personal? && organization.trial_ends_at.present?
    return if organization.billing_registered?

    end_date = organization.trial_ends_at.to_date
    day = organization.signup_day_number(today)

    if organization.in_trial?
      if day.between?(2, 5)
        "getting_started" unless organization.schedule_made?
      elsif day.between?(6, 9)
        "tips"
      elsif day >= Organization::SURVEY_FROM_DAY && Feedback.extension_offer_for_organization?(organization)
        day <= 12 ? "survey_invite" : "survey_last_call"
      elsif day >= 13 && today >= end_date - 4
        "trial_ending"
      end
    elsif organization.free_tier? && today.between?(end_date + 1, end_date + TRIAL_ENDED_GRACE_DAYS)
      "trial_ended"
    end
  end

  # 案内を受け取る人(その会社の管理者で、アドレスの確認が済み、案内を止めていない人)
  def self.recipients_for(organization)
    organization.users.admin.where.not(email_verified_at: nil).where(trial_mails_stopped_at: nil).order(:id)
  end

  # 今日送る案内を、まだ送っていない会社に送る(SendTrialMailsJob から毎日)
  def self.deliver_due!(now: Time.current)
    today = now.to_date
    # 試用が終わったお知らせの幅を過ぎた会社は調べない
    oldest = now - (TRIAL_ENDED_GRACE_DAYS + 1).days
    Organization.personal.where(trial_ends_at: oldest..).find_each do |organization|
      kind = due_kind(organization, today:)
      next if kind.nil? || organization.trial_mail_deliveries.exists?(kind:)
      next if ADDRESS_REQUIRED_KINDS.include?(kind) && TrialMailer.sender_address.nil?

      users = recipients_for(organization).to_a
      next if users.empty?

      begin
        organization.trial_mail_deliveries.create!(kind:, sent_at: now)
      rescue ActiveRecord::RecordNotUnique
        next # 同時に動いた別のジョブが先に送った
      end
      users.each { |user| TrialMailer.public_send(kind, user).deliver_later }
    end
  end
end
