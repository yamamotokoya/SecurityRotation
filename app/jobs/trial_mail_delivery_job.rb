# 試用中の案内メール(TrialMailer)を送るジョブ。送った記録(TrialMailDelivery)は送る前に残すので、
# 送信に失敗したまま終わると二度と送られない。そこで、送信の失敗(Resend の一時的な不調など)は
# 間隔をあけて数回やり直す(10分・20分・40分…と延ばし、5回まで)。
# TrialMailer だけがこのジョブを使う(パスワード・お支払いなど、ほかのメールの動きは変えない)。
# 送る前に会社・ユーザーが消えていたら、やり直さずに捨てる
class TrialMailDeliveryJob < ActionMailer::MailDeliveryJob
  retry_on StandardError, wait: ->(executions) { (10 * 2**(executions - 1)).minutes }, attempts: 5
  discard_on ActiveJob::DeserializationError
end
