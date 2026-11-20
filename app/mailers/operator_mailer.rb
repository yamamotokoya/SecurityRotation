# 運営者への知らせ(お客さまには送らない)。宛先は法人プランの申し込みの知らせと同じ
# (CorporateApplicationMailer::OPERATOR_EMAIL)
class OperatorMailer < ApplicationMailer
  # 試用を延ばした会社の、Stripe の試用の終わりをずらせなかった(StripeTrialExtensionJob)
  # charged: 延ばす前の試用の終わりを過ぎた(最初の請求が済んでいるかもしれない)
  def stripe_trial_extension_failed(organization, error_message, charged: false)
    @organization = organization
    @error_message = error_message
    @charged = charged
    mark = charged ? "（請求済みの可能性）" : ""
    mail to: CorporateApplicationMailer::OPERATOR_EMAIL,
      subject: "【ローテポン】Stripe の試用の終わりをずらせませんでした#{mark}: #{organization.name}"
  end
end
