# スタッフからの報告の送り元(IP アドレスのハッシュ)を、30日たったら消す(毎日。config/recurring.yml)。
# 全会社・全現場が対象。報告の本文と名前は消さない(決まりは StaffReport の先頭)
class ForgetStaffReportIpsJob < ApplicationJob
  queue_as :default

  def perform
    StaffReport.forget_old_ips!
  end
end
