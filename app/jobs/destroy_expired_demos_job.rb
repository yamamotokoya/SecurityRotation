# 期限(Organization::DEMO_HOURS 時間)を過ぎた見本の会社を消す(15分ごと。config/recurring.yml)。
# 期限切れが無くなるまで(1回 DemoSite::DESTROY_TIME_LIMIT まで)、1社ずつ間をあけて消す。
# 消せなかった会社はあとに回す(決まりは DemoSite の先頭)
class DestroyExpiredDemosJob < ApplicationJob
  queue_as :default

  def perform
    DemoSite.destroy_expired!(pause: Rails.env.test? ? 0 : 0.5)
  end
end
