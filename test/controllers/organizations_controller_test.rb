require "test_helper"

class OrganizationsControllerTest < ActionDispatch::IntegrationTest
  test "管理者は会社の設定を開ける" do
    sign_in_as users(:one)
    get organization_url
    assert_response :success
    assert_match "現場2", response.body
    assert_no_match "別の会社の現場", response.body
  end

  test "現場の責任者は会社の設定を開けない" do
    sign_in_as users(:two)
    get organization_url
    assert_redirected_to root_url
  end

  test "現場を追加すると、その現場に切り替わる" do
    sign_in_as users(:one)
    post organization_sites_url, params: { site: { name: "新しい現場" } }
    site = Site.find_by!(name: "新しい現場")
    assert_equal organizations(:one), site.organization

    get posts_url
    assert_no_match "FixturePostOne", response.body
  end

  test "現場を消すと中のデータも消え、ほかの現場のデータと会社の名簿は残る" do
    sign_in_as users(:one)
    staff = staffs(:one)
    post = Current.set(site: sites(:two)) do
      staff.join_current_site!
      staff.work_histories.create!(work_date: Date.current)
      group = RotationGroup.create!(name: "現場2のグループ")
      Post.create!(name: "現場2の門", rotation_type: "single_post").tap do |p|
        group.schedule_slots.create!(staff:, post: p, start_time: "09:00", end_time: "10:00", work_date: Date.current)
      end
    end

    delete organization_site_url(sites(:two))
    assert_redirected_to organization_url
    assert_not Site.exists?(sites(:two).id)
    assert_not Post.unscoped.exists?(post.id)
    assert_equal 0, ScheduleSlot.unscoped.joins(:rotation_group).where(rotation_groups: { site_id: sites(:two).id }).count
    assert Post.unscoped.exists?(posts(:one).id)
    assert Staff.unscoped.exists?(staff.id)
  end

  test "ユーザーを追加でき、担当の現場は自分の会社の現場だけ付く" do
    sign_in_as users(:one)
    post organization_users_url, params: { user: { email_address: "boss@example.com", password: "secret-pass-1", role: "manager",
                                                   site_ids: [ sites(:two).id, sites(:other).id ] } }
    user = User.find_by!(email_address: "boss@example.com")
    assert user.manager?
    assert_equal [ sites(:two) ], user.sites.to_a

    sign_out
    sign_in_as user, site: nil
    get posts_url
    assert_response :success
    patch current_site_url, params: { site_id: sites(:one).id }
    assert_equal "その現場は選べません。", flash[:alert]
  end

  test "自分を管理者から外したり、自分を削除したりはできない" do
    sign_in_as users(:one)
    patch organization_user_url(users(:one)), params: { user: { role: "manager" } }
    assert users(:one).reload.admin?
    delete organization_user_url(users(:one))
    assert User.exists?(users(:one).id)
  end

  test "会社の名簿から消すと、全現場の出勤・時間割からも消える" do
    sign_in_as users(:one)
    staff = staffs(:one)
    Current.set(site: sites(:two)) do
      staff.join_current_site!
      staff.work_histories.create!(work_date: Date.current)
    end

    delete organization_staff_url(staff)
    assert_redirected_to organization_url
    assert_not Staff.unscoped.exists?(staff.id)
    assert_not WorkHistory.unscoped.exists?(staff_id: staff.id)
    assert_not ScheduleSlot.unscoped.exists?(staff_id: staff.id)
  end
end
