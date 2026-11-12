require "test_helper"

class StaffReportTest < ActiveSupport::TestCase
  test "本文は前後の空白と改行の形をそろえ、名前は空なら残さない" do
    report = StaffReport.create!(body: "  1行目\r\n2行目  ", reporter_name: "  ")
    assert_equal "1行目\n2行目", report.body
    assert_nil report.reporter_name
    assert_equal "匿名", report.display_name
  end

  test "送り元は IPv6 なら /64 に丸め、IPv4 はそのまま変える" do
    assert_equal StaffReport.digest_ip("2001:db8:1:2::1"), StaffReport.digest_ip("2001:db8:1:2:ffff::9")
    assert_not_equal StaffReport.digest_ip("2001:db8:1:2::1"), StaffReport.digest_ip("2001:db8:1:3::1")
    assert_not_equal StaffReport.digest_ip("192.0.2.1"), StaffReport.digest_ip("192.0.2.2")
    assert_equal 64, StaffReport.digest_ip("でたらめ").size # 読めない値でも落ちない
  end

  test "名前は30字まで" do
    report = StaffReport.new(body: "報告", reporter_name: "あ" * (StaffReport::NAME_MAX + 1))
    assert_not report.valid?
    assert_includes report.errors.full_messages, "名前は#{StaffReport::NAME_MAX}字までにしてください"
  end

  test "10分に3件の数え上げは、同じ現場・同じ送り元・10分以内の分だけ" do
    digest = StaffReport.digest_ip("192.0.2.1")
    2.times { StaffReport.create!(body: "報告", ip_digest: digest) }
    travel_to(11.minutes.ago) { StaffReport.create!(body: "前の報告", ip_digest: digest) }
    Current.set(site: sites(:two)) { StaffReport.create!(body: "別の現場", ip_digest: digest) }
    assert_not StaffReport.too_many_from?(digest)

    StaffReport.create!(body: "3件目", ip_digest: digest)
    assert StaffReport.too_many_from?(digest)
    assert_not StaffReport.too_many_from?(StaffReport.digest_ip("192.0.2.2"))
  end

  test "現場を消すと、その現場の報告も消える" do
    Current.set(site: sites(:two)) { StaffReport.create!(body: "現場2の報告") }
    StaffReport.create!(body: "現場1の報告")
    sites(:two).destroy_with_data!
    assert_equal [ "現場1の報告" ], StaffReport.unscoped.pluck(:body)
  end
end
