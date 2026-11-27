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
      NgPair.create!(staff:, ng_staff: Staff.create!(name: "#{label}の隊員2", employee_number: "#{label}-2"), reason: "#{label}のNG")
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

  test "ほかの会社のスタッフと同じ社員番号・氏名で登録しても、ほかの会社の人は加わらない(自分の会社の新しい人になる)" do
    sign_in_as users(:one)
    @other_org_staff.update_columns(employee_number: "OTHER-ORG-1") if @other_org_staff.employee_number.blank?

    post staffs_url, params: { staff: { employee_number: @other_org_staff.employee_number, name: @other_org_staff.name } }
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

# 空の現場を2つ作り、それぞれでサンプルから時間割まで作っても混ざらないこと
class TwoSitesFlowTest < ActionDispatch::IntegrationTest
  test "現場ごとにサンプルを入れて時間割まで作れ、名前が同じでも混ざらない" do
    sign_in_as users(:one)
    sites = %w[A現場 B現場].map do |name|
      post organization_sites_url, params: { site: { name: } }
      Site.find_by!(name:)
    end

    sites.each do |site|
      patch current_site_url, params: { site_id: site.id }
      post load_sample_onboarding_url
      post daily_plan_rotation_url, params: { policy: "standard" }
      post generate_by_code_rotation_groups_url
      get board_rotation_groups_url(view: "place")
      # 説明文ではなく、時間割の表の列の見出しに配置場所の名前が出ていること(救護室は説明文に出てこない)
      assert_select "th.place-col-head .place-col-name", text: "救護室", minimum: 1
    end

    a, b = sites
    groups_a = RotationGroup.unscoped.where(site: a)
    groups_b = RotationGroup.unscoped.where(site: b)
    assert groups_a.exists? && groups_b.exists?
    assert ScheduleSlot.unscoped.where(rotation_group: groups_a).exists?
    assert ScheduleSlot.unscoped.where(rotation_group: groups_b).exists?
    # サンプルのスタッフは会社の名簿で1人ずつ、両方の現場に入る
    assert_equal 1, Staff.unscoped.where(employee_number: "D001").count
    assert_equal [ a, b ].sort_by(&:id), Staff.unscoped.find_by!(employee_number: "D001").sites.order(:id).to_a

    # A でサンプルを消しても B の時間割とスタッフは残る
    patch current_site_url, params: { site_id: a.id }
    delete clear_sample_onboarding_url
    assert_not Post.unscoped.where(site: a, sample: true).exists?
    assert Post.unscoped.where(site: b, sample: true).exists?
    assert Staff.unscoped.exists?(employee_number: "D001")
    assert ScheduleSlot.unscoped.where(rotation_group: groups_b).exists?
  end
end
