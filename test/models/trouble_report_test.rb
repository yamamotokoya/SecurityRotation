require "test_helper"

class TroubleReportTest < ActiveSupport::TestCase
  def build(**attrs)
    report = TroubleReport.new(site: sites(:one), category: "trouble", occurred_at: Time.current, body: "口論", **attrs)
    report.write_author(users(:one))
    report
  end

  test "区分は5つで、札には文字を出す" do
    assert_equal %w[トラブル 事故 傷病者 迷子捜索 その他], TroubleReport::CATEGORIES.values
    assert_equal "迷子捜索", build(category: "lost_person").category_label
  end

  test "起きた日時は、少しのずれを除いて先の日時にできない" do
    assert build(occurred_at: 5.minutes.from_now).valid?
    report = build(occurred_at: 1.hour.from_now)
    assert_not report.valid?
    assert_includes report.errors.full_messages, "起きた日時は今より前の日時にしてください"
  end

  test "見られる範囲: 管理者は会社の全現場、責任者は担当の現場" do
    a = build.tap(&:save!)
    b = build(site: sites(:two)).tap(&:save!)
    assert_equal [ a, b ].sort, TroubleReport.visible_to(users(:one)).sort
    assert_equal [ a ], TroubleReport.visible_to(users(:two)).to_a
  end

  test "法人と complimentary と、個人プランのお試し中だけが使える" do
    org = organizations(:one)
    assert org.trouble_reports?
    org.plan = "corporate"
    assert org.trouble_reports?
    org.assign_attributes(plan: "personal", trial_ends_at: 10.days.from_now)
    assert org.trouble_reports?
    org.assign_attributes(trial_ends_at: 1.day.ago, subscription_status: "active")
    assert_not org.trouble_reports?
  end

  test "会社を消すと、トラブル報告とコメントも消える" do
    org = organizations(:other)
    user = User.create!(email_address: "x@example.com", password: "password", organization: org, role: "admin")
    report = TroubleReport.new(site: sites(:other), category: "other", occurred_at: Time.current, body: "x")
    report.write_author(user)
    report.save!
    report.comments.create!(body: "c", author_email: "x@example.com", author_role: "admin")
    Current.site = nil
    org.sites.each(&:destroy_with_data!)
    org.destroy!
    assert_not TroubleReport.exists?(report.id)
    assert_equal 0, TroubleReportComment.where(trouble_report_id: report.id).count
  end
end
