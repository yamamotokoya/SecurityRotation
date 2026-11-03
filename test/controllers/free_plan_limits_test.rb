require "test_helper"

# 個人プランのお試しが終わって支払いが無いとき(無料プラン)の上限
class FreePlanLimitsTest < ActionDispatch::IntegrationTest
  setup do
    @organization = organizations(:one)
    @organization.update!(plan: "personal", trial_ends_at: 1.day.ago)
    sign_in_as users(:one)
  end

  def attend!(count)
    count.times.map do |i|
      Staff.create!(name: "出勤#{i}", employee_number: "F#{i}").tap { |s| s.work_histories.create!(work_date: Date.current) }
    end
  end

  test "10人までは出勤にでき、11人目は止まって案内が出る" do
    attend!(9)
    post toggle_attendance_staff_url(staffs(:one))
    assert Staff.attending_on(Date.current).exists?(staffs(:one).id)

    post toggle_attendance_staff_url(staffs(:two))
    assert_equal AttendanceLimit.message, flash[:alert]
    assert_not Staff.attending_on(Date.current).exists?(staffs(:two).id)
  end

  test "まとめて出勤にするとき、上限を超える人数なら誰も出勤にせず、あと何人までかを出す" do
    attend!(9)
    post attend_staffs_url, params: { staff_ids: [ staffs(:one).id, staffs(:two).id ] }

    assert_match "2人を選びましたが、あと1人までしか出勤にできません", flash[:alert]
    assert_equal 9, Staff.attending_on(Date.current).count
  end

  test "上限に達していても、休みにはできる" do
    attend!(10)
    staff = Staff.attending_on(Date.current).first
    post toggle_attendance_staff_url(staff)
    assert_not Staff.attending_on(Date.current).exists?(staff.id)
  end

  test "CSV の取り込みでは、上限を超える分は名簿にだけ入る" do
    attend!(9)
    csv = Rack::Test::UploadedFile.new(StringIO.new("社員番号,氏名\nC1,一\nC2,二\nC3,三\n"), "text/csv", original_filename: "r.csv")
    post import_staffs_url, params: { file: csv }

    assert_equal 3, Staff.where(employee_number: %w[C1 C2 C3]).count
    assert_equal 10, Staff.attending_on(Date.current).count
    assert_match "2人は名簿にだけ入れ", flash[:alert]
  end

  test "11人以上出勤している日は、自動配置と時間割作成が止まる" do
    attend!(11)
    post rotation_url, params: { policy: "target_just" }
    assert_match "1日10人まで", flash[:alert]
    post generate_by_code_rotation_groups_url
    assert_match "1日10人まで", flash[:alert]
  end

  test "お試し中・支払い済み・上限なしの会社は11人以上を出勤にできる" do
    attend!(10)
    [ { trial_ends_at: 3.days.from_now }, { trial_ends_at: 1.day.ago, subscription_status: "active" }, { plan: "complimentary" } ].each do |attrs|
      @organization.update!(plan: "personal", subscription_status: nil, **attrs)
      assert AttendanceLimit.new(organization: @organization).allows_adding?, attrs.inspect
    end
    post toggle_attendance_staff_url(staffs(:one))
    assert Staff.attending_on(Date.current).exists?(staffs(:one).id)
  end

  test "個人プランでは2つ目の現場を作れない" do
    sites(:two).destroy_with_data!
    post organization_sites_url, params: { site: { name: "2つ目" } }
    assert_match "個人プランで使える現場は1つまで", flash[:alert]
    assert_not Site.exists?(name: "2つ目")
  end
end
