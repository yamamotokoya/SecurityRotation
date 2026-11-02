require "test_helper"

# 会社・現場をまたいでデータが見えたり触れたりしないこと
class TenantIsolationTest < ActionDispatch::IntegrationTest
  setup do
    @other_site_post, @other_site_staff, @other_site_group = build_site_data(sites(:two), "現場2")
    @other_org_post, @other_org_staff, @other_org_group = build_site_data(sites(:other), "別会社")
  end

  def build_site_data(site, label)
    Current.set(site:) do
      post = Post.create!(name: "#{label}の門", rotation_type: "single_post")
      staff = Staff.create!(name: "#{label}の隊員", employee_number: "#{label}-1", notes: "#{label}の備考")
      group = RotationGroup.create!(name: "#{label}のグループ")
      group.schedule_slots.create!(staff:, post:, start_time: "09:00", end_time: "10:00", work_date: Date.current)
      NgPair.create!(staff:, ng_staff: staff.dup.tap { |s| s.employee_number = "#{label}-2"; s.save! }, reason: "#{label}のNG")
      [ post, staff, group ]
    end
  end

  test "一覧には今の現場のデータだけが出る" do
    sign_in_as users(:one)

    get posts_url
    assert_no_match "現場2の門", response.body
    assert_no_match "別会社の門", response.body
    get staffs_url
    assert_no_match "別会社の隊員", response.body
    get ng_pairs_url
    assert_no_match(/現場2のNG|別会社のNG/, response.body)
    get rotation_groups_url
    assert_no_match "現場2のグループ", response.body
    get board_rotation_groups_url
    assert_no_match "現場2の隊員", response.body
  end

  test "ほかの現場・ほかの会社のデータを ID で直接開いても見つからない" do
    sign_in_as users(:one)

    [ @other_site_post, @other_org_post ].each do |post|
      get post_url(post)
      assert_response :not_found
    end
    [ @other_site_group, @other_org_group ].each do |group|
      get rotation_group_url(group)
      assert_response :not_found
    end
    [ @other_site_staff, @other_org_staff ].each do |staff|
      get staff_url(staff)
      assert_response :not_found
    end
    slot = ScheduleSlot.unscoped.find_by!(staff: @other_org_staff)
    patch swap_schedule_slot_url(ScheduleSlot.unscoped.find_by!(rotation_group: rotation_groups(:one))), params: { target_slot_id: slot.id }, as: :json
    assert_response :not_found
  end

  test "ほかの会社のスタッフは名簿から加えられない" do
    sign_in_as users(:one)

    post join_staffs_url, params: { staff_id: @other_org_staff.id }
    assert_not @other_org_staff.site_staffs.exists?(site: sites(:one))
  end

  test "管理者は会社の現場を切り替えられ、切り替えた先のデータだけが出る" do
    sign_in_as users(:one)

    patch current_site_url, params: { site_id: sites(:two).id }
    get posts_url
    assert_match "現場2の門", response.body
    assert_no_match "FixturePostOne", response.body

    patch current_site_url, params: { site_id: sites(:other).id }
    assert_equal "その現場は選べません。", flash[:alert]
  end

  test "現場の責任者は担当の現場にしか切り替えられない" do
    sign_in_as users(:two)

    patch current_site_url, params: { site_id: sites(:two).id }
    assert_equal "その現場は選べません。", flash[:alert]
    get posts_url
    assert_no_match "現場2の門", response.body
  end

  test "共有リンクは、そのリンクの現場の時間割だけを出す" do
    work_day = Current.set(site: sites(:two)) { WorkDay.for(Date.current).tap(&:issue_share_token!) }

    get shared_schedule_url(work_day.share_token)
    assert_response :success
    assert_match "現場2の隊員", response.body
    assert_no_match "別会社の隊員", response.body
    assert_no_match "FixtureRotationGroupOne", response.body
  end
end
