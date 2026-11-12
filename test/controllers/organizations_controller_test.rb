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

  def staff_in_two_sites
    staff = staffs(:one)
    Current.set(site: sites(:two)) do
      staff.join_current_site!
      staff.work_histories.create!(work_date: Date.current)
    end
    staff
  end

  test "退職したとして名簿から消すと、全現場の出勤・時間割から外れ、出勤の記録は退職として残る" do
    sign_in_as users(:one)
    staff = staff_in_two_sites

    delete organization_staff_url(staff, reason: "retired")
    assert_redirected_to organization_url
    assert_equal "「#{staff.name}」さんを退職として会社の名簿から削除しました。出勤の記録は残ります。", flash[:notice]
    assert_not Staff.unscoped.exists?(staff.id)
    assert_not WorkHistory.unscoped.exists?(staff_id: staff.id)
    assert_not ScheduleSlot.unscoped.exists?(staff_id: staff.id)
    kept = WorkHistory.unscoped.retired.find_by!(site: sites(:two), work_date: Date.current)
    assert_equal [ staff.employee_number, staff.name, Date.current ], [ kept.employee_number, kept.staff_name, kept.retired_on ]
  end

  test "間違えて登録したとして名簿から消すと、出勤の記録も消える" do
    sign_in_as users(:one)
    staff = staff_in_two_sites

    delete organization_staff_url(staff, reason: "mistake")
    assert_redirected_to organization_url
    assert_equal "「#{staff.name}」さんを会社の名簿から削除しました。出勤の記録も消しました。", flash[:notice]
    assert_not Staff.unscoped.exists?(staff.id)
    assert_not WorkHistory.unscoped.exists?(staff_id: staff.id)
    assert_empty WorkHistory.unscoped.retired
  end

  test "理由を選ばない・分からない理由では、名簿から消さない" do
    sign_in_as users(:one)
    staff = staff_in_two_sites
    [ {}, { reason: "" }, { reason: "destroy" }, { reason: [ "retired" ] } ].each do |params|
      delete organization_staff_url(staff), params: params
      assert_redirected_to organization_url
      assert_equal "削除する理由（退職した／間違えて登録した）を選んでください。", flash[:alert]
    end
    assert Staff.unscoped.exists?(staff.id)
    assert_equal 2, WorkHistory.unscoped.where(staff_id: staff.id).count
  end

  test "名簿から削除は、理由のボタンが2つあり、確認の文が理由に合っている" do
    sign_in_as users(:one)
    get organization_url
    staff = staffs(:one)
    path = organization_staff_path(staff)
    assert_select "details.roster-remove summary", text: "名簿から削除"
    assert_select "form[action='#{path}'] input[name=reason][value=retired]", 1
    assert_select "form[action='#{path}'] input[name=reason][value=mistake]", 1
    assert_select "form[action='#{path}']", 2
    assert_select "form[action='#{path}'][data-turbo-confirm*='退職として会社の名簿から削除します'][data-turbo-confirm*='出勤の記録は残り、CSV の出勤の一覧に退職として出ます']" do
      assert_select "button", text: "退職した"
    end
    assert_select "form[action='#{path}'][data-turbo-confirm*='これまでの出勤の記録も消えます']" do
      assert_select "button", text: "間違えて登録した"
    end
  end

  test "名簿から消した人がいても、出勤の切り替えとスタッフ一覧は動く" do
    sign_in_as users(:one)
    staffs(:one).work_histories.create!(work_date: Date.current)
    delete organization_staff_url(staffs(:one), reason: "retired")

    get staffs_url
    assert_response :success
    post toggle_attendance_staff_url(staffs(:two))
    assert_equal [ staffs(:two).id ], Staff.attending_on(Date.current).ids
    post toggle_attendance_staff_url(staffs(:two))
    assert_empty Staff.attending_on(Date.current)
    assert_equal 1, WorkHistory.retired.where(work_date: Date.current).count
  end
end
