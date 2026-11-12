require "test_helper"

# スタッフからの報告の送り元(IP アドレスのハッシュ)は30日で消す。報告の本文と名前は残す
class ForgetStaffReportIpsJobTest < ActiveJob::TestCase
  test "30日より前の報告の送り元だけを、全現場から消す" do
    digest = StaffReport.digest_ip("192.0.2.1")
    old = travel_to(31.days.ago) { StaffReport.create!(body: "古い報告", reporter_name: "鈴木", ip_digest: digest) }
    old_other_site = travel_to(31.days.ago) do
      Current.set(site: sites(:other)) { StaffReport.create!(body: "別の会社の古い報告", ip_digest: digest) }
    end
    recent = travel_to(29.days.ago) { StaffReport.create!(body: "新しい報告", ip_digest: digest) }

    Current.reset # ジョブはリクエストの外(現場が決まっていない)で動く
    ForgetStaffReportIpsJob.perform_now

    assert_nil old.reload.ip_digest
    assert_nil StaffReport.unscoped.find(old_other_site.id).ip_digest
    assert_equal digest, StaffReport.unscoped.find(recent.id).ip_digest
    assert_equal "古い報告", old.body
    assert_equal "鈴木", old.reporter_name
  end

  test "毎日動くよう、定期実行に入っている" do
    recurring = YAML.load_file(Rails.root.join("config/recurring.yml"))
    assert_equal "ForgetStaffReportIpsJob", recurring.dig("production", "forget_staff_report_ips", "class")
  end
end
