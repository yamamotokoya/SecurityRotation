require "test_helper"
require "minitest/mock"

# 時間割に手動で入れた変更が「誰が・いつ・何を・どう変えた」で残ること
class ScheduleChangeLogsTest < ActionDispatch::IntegrationTest
  include RecordTestHelper

  setup do
    sign_in_as users(:one)
    @group = record_group("変更A班")
    @gate = Post.create!(name: "正面ゲート", required_count: 1, rotation_type: "single_post")
    @east = Post.create!(name: "東門", required_count: 1, rotation_type: "single_post")
    @suzuki = Staff.create!(name: "鈴木", employee_number: "C001")
    @tanaka = Staff.create!(name: "田中", employee_number: "C002")
  end

  test "名札を入れ替えると、どのコマが誰から誰に変わったかと、変えた人のメールアドレスが残る" do
    a = record_slot(@group, @suzuki, "10:00", "11:00", date: Date.current, post: @gate)
    b = record_slot(@group, @tanaka, "10:00", "11:00", date: Date.current, post: @east)

    patch swap_schedule_slot_path(a), params: { target_slot_id: b.id }, as: :json
    assert_response :success

    log = ScheduleChangeLog.sole
    assert_equal "名札の入れ替え", log.summary
    assert_equal "one@example.com", log.user_email
    assert_equal Date.current, log.work_date
    assert_includes log.details, "10:00〜11:00 正面ゲート: 鈴木 → 田中"
    assert_includes log.details, "10:00〜11:00 東門: 田中 → 鈴木"
    assert_includes log.descriptions, "10:00〜11:00 正面ゲート: 鈴木 → 田中（one@example.com が変更）"
  end

  test "入れ替えが断られたときは、変更の記録を残さない" do
    a = record_slot(@group, @suzuki, "09:00", "10:00", date: Date.current, post: @gate)
    b = record_slot(@group, @tanaka, "10:00", "11:00", date: Date.current, post: @east)
    record_slot(@group, @suzuki, "10:00", "11:00", date: Date.current, type: :rest)

    patch swap_schedule_slot_path(a), params: { target_slot_id: b.id }, as: :json
    assert_response :unprocessable_entity
    assert_not ScheduleChangeLog.exists?
  end

  test "時間割を作ると記録に残り、顔ぶれが変わらない作り直しも「作った」ことは残す" do
    @group.update!(start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("10:00"))
    @group.post_ids = [ @gate.id ]
    @gate.post_activations.create!(active_date: Date.current)
    @group.set_staffs_on!(Date.current, [ @suzuki.id ])

    post generate_schedule_rotation_group_path(@group)
    first = ScheduleChangeLog.order(:id).last
    assert_equal "ローテーション「変更A班」の時間割の作成", first.summary
    assert first.details.any? { |line| line.include?("正面ゲート: 鈴木 が入る") }, first.details.inspect

    post generate_schedule_rotation_group_path(@group)
    second = ScheduleChangeLog.order(:id).last
    assert_not_equal first, second
    assert_empty second.details
  end

  test "2人の担当を丸ごと入れ替えた変更も残る" do
    record_slot(@group, @suzuki, "10:00", "11:00", date: Date.current, post: @gate)
    record_slot(@group, @tanaka, "10:00", "11:00", date: Date.current, post: @east)
    @group.set_staffs_on!(Date.current, [ @suzuki.id, @tanaka.id ])

    patch swap_staff_schedules_rotation_group_path(@group), params: { staff_a_id: @suzuki.id, staff_b_id: @tanaka.id }, as: :json
    assert_response :success
    log = ScheduleChangeLog.sole
    assert_equal "2人の担当を丸ごと入れ替え", log.summary
    assert_includes log.details, "10:00〜11:00 正面ゲート: 鈴木 → 田中"
  end

  test "時間割の一括作成が断られたとき(出勤の上限を超えているなど)は、変更の記録を残さない" do
    limit = Object.new
    def limit.exceeded? = true
    def limit.exceeded_message(_action) = "上限を超えています。"
    AttendanceLimit.stub(:new, limit) { post generate_by_code_rotation_groups_path }
    assert_redirected_to rotation_path
    assert_not ScheduleChangeLog.exists?
  end

  test "時間割を控えられなくても、入れ替えはそのまま済ませ、変更の記録だけ飛ばす" do
    a = record_slot(@group, @suzuki, "10:00", "11:00", date: Date.current, post: @gate)
    b = record_slot(@group, @tanaka, "10:00", "11:00", date: Date.current, post: @east)

    ScheduleSnapshot.stub(:capture, ->(_date) { raise "控えに失敗" }) do
      patch swap_schedule_slot_path(a), params: { target_slot_id: b.id }, as: :json
    end
    assert_response :success
    assert_equal @tanaka.id, a.reload.staff_id
    assert_not ScheduleChangeLog.exists?
  end

  test "配置場所を消して編集中の日の時間割が変わったら、変更の記録に残す" do
    record_slot(@group, @suzuki, "10:00", "11:00", date: Date.current, post: @gate)
    delete post_path(@gate)
    log = ScheduleChangeLog.sole
    assert_equal "配置場所「正面ゲート」の削除", log.summary
    assert_includes log.details, "10:00〜11:00 正面ゲート: 鈴木 が外れる"
  end

  test "班を消して編集中の日の時間割が変わったら、変更の記録に残す" do
    record_slot(@group, @suzuki, "10:00", "11:00", date: Date.current, post: @gate)
    delete rotation_group_path(@group)
    assert_equal "ローテーション「変更A班」の削除", ScheduleChangeLog.sole.summary
  end

  test "スタッフを会社の名簿から消して時間割が変わったら、変更の記録に残す" do
    record_slot(@group, @suzuki, "10:00", "11:00", date: Date.current, post: @gate)
    delete organization_staff_path(@suzuki, reason: "retired")
    log = ScheduleChangeLog.sole
    assert_equal "スタッフを会社の名簿から削除", log.summary
    assert_includes log.details, "10:00〜11:00 正面ゲート: 鈴木 が外れる"
  end
end
