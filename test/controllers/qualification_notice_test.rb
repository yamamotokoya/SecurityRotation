require "test_helper"

# 資格の要る配置場所に資格者がいないコマの知らせは、責任者の画面にだけ出す(スタッフ向けの共有リンクには出さない)
class QualificationNoticeTest < ActionDispatch::IntegrationTest
  setup do
    @date = Date.current
    @group = RotationGroup.create!(name: "検証ゲート", rotation_type: "single_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("09:00"), slot_duration_minutes: 30)
    @post = Post.create!(name: "資格ゲート", required_count: 1, rotation_type: "single_post")
    @group.posts << @post
    license = Qualification.create!(name: "施設警備2級")
    @post.post_qualification_requirements.create!(qualification: license, required_count: 1)
    @holder = Staff.create!(name: "山田").tap { |s| s.staff_qualifications.create!(qualification: license) }
    @plain = Staff.create!(name: "鈴木")
    @group.set_staffs_on!(@date, [ @holder.id, @plain.id ])
    RotationScheduleGenerator.new(@group, date: @date).call
  end

  test "資格者がいないコマの知らせは時間割の画面に出て、共有リンクには出ない" do
    sign_in_as users(:one)
    get rotation_group_url(@group)
    # 資格者の休憩中のための知らせは、本当の不足(qual-status-short)より弱い見た目
    assert_select "#rotation-board-#{@group.id} .qual-status-resting", text: "08:30〜09:00 は資格者（山田さん）が休憩中のため、「資格ゲート」（必要な資格: 施設警備2級）に資格者がいません"
    assert_select "#rotation-board-#{@group.id} .qual-status-short", count: 0

    post share_link_path
    token = WorkDay.find_by!(date: @date).share_token
    sign_out
    get shared_schedule_path(token)
    assert_response :success
    assert_no_match "資格者がいません", response.body
  end

  test "経験者の知らせは時間割の画面に出て、共有リンクには出ない" do
    @post.update!(min_a_count: 1)
    sign_in_as users(:one)
    get rotation_group_url(@group)
    assert_select "#rotation-board-#{@group.id} .qual-status-resting", text: /「資格ゲート」（A以上 1名必要）に A以上の人がいません/

    post share_link_path
    token = WorkDay.find_by!(date: @date).share_token
    sign_out
    get shared_schedule_path(token)
    assert_response :success
    assert_no_match "A以上の人がいません", response.body
  end
end
