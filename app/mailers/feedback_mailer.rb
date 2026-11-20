# 試用のアンケート(Feedback の先頭)が届いたことを、運営者に知らせる。
# 宛先は法人プランの申し込みの知らせと同じ(CorporateApplicationMailer::OPERATOR_EMAIL)。
# 返信すると本人に届く(reply_to が本人)のは、「くわしく聞かせてもらってもよい」にチェックがあるときだけ
class FeedbackMailer < ApplicationMailer
  def notify_operator(feedback)
    @feedback = feedback
    @organization = feedback.organization
    options = { to: CorporateApplicationMailer::OPERATOR_EMAIL,
                subject: "【ローテポン】試用のアンケート: #{@organization.name}" }
    options[:reply_to] = feedback.email_address if feedback.contact_ok?
    mail(**options)
  end
end
