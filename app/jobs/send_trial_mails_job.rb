# 個人プランの試用中の案内メールを送る(毎朝9時・日本時間。config/recurring.yml)。
# 送る相手・日付・二重に送らない決まりは TrialMailDelivery の先頭
class SendTrialMailsJob < ApplicationJob
  queue_as :default

  def perform
    TrialMailDelivery.deliver_due!
  end
end
