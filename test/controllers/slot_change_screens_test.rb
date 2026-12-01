require "test_helper"

# 時間割のマスを押して「休憩」か「必要な時間の配置場所」に変える画面(ScheduleSlotsController#change・SlotChangesHelper)
class SlotChangeScreensTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @date = Date.current
    Site.update_all(shared_relief: false)
    ScheduleSlot.delete_all
    @gate = Post.create!(name: "正面ゲート", rotation_type: "single_post", required_count: 1).tap { |p| p.post_activations.create!(active_date: @date) }
    @group = RotationGroup.create!(name: "正面", rotation_type: "single_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("12:00"), slot_duration_minutes: 60).tap { |g| g.posts << @gate }
    # どこにも組み込まない必要な時間の配置場所には、その時間に休憩中の人が自動で入る(OpenPostFiller。2026-12-01)。
    # ここでは休憩中の人が1人しかいないので、2人の配置場所にして1人分を空けておき、手動で回す先に出す
    @patrol = Post.create!(name: "閉館の見回り", rotation_type: "single_post", required_count: 2, need_start: "10:00", need_end: "11:00")
                  .tap { |p| p.post_activations.create!(active_date: @date) }
    @allday = Post.create!(name: "一日中の受付", rotation_type: "single_post", required_count: 1).tap { |p| p.post_activations.create!(active_date: @date) }
    @people = %w[伊藤 鈴木].map { |n| Staff.create!(name: n) }
    @group.set_staffs_on!(@date, @people.map(&:id))
    RotationScheduleGenerator.new(@group, date: @date).call
  end

  def duty_at(time) = @group.slots_on(@date).find_by!(start_time: Time.zone.parse(time), slot_type: :duty)

  test "名札・マスに、選べるもの(その時刻に必要な時間の配置場所だけ)の data が付く" do
    get rotation_group_url(@group)
    ten, eight = duty_at("10:00"), duty_at("08:00")
    assert_select "li.place-tag[data-slot-id='#{ten.id}'][data-action='click->tap-swap#pickSlot'][data-change-url=?]", change_schedule_slot_path(ten)
    choices = ->(slot) { JSON.parse(css_select("li.place-tag[data-slot-id='#{slot.id}']").first["data-choices"]) }
    assert_equal [ [ @patrol.id, "閉館の見回り" ] ], choices.(ten), "必要な時間が重なる配置場所だけ(一日中の配置場所は出さない)"
    assert_empty choices.(eight), "必要な時間の配置場所が無い時刻は、休憩(と元に戻す)だけ"
    assert_select "li.place-tag[data-slot-id='#{ten.id}'][data-changed='0'][data-off='0']"

    get board_rotation_groups_url(view: "person")
    assert_select "td[data-edit-slot-id='#{ten.id}'][data-change-url=?][data-choices]", change_schedule_slot_path(ten)
  end

  test "変えたマスの時刻から後だけ作り直す(それより前の手動の入れ替えは残る)" do
    eight = @group.slots_on(@date).where(start_time: Time.zone.parse("08:00")).to_a
    duty, rest = eight.partition(&:duty?).map(&:first)
    duty_staff, rest_staff = duty.staff_id, rest.staff_id
    duty.update!(staff_id: rest_staff)
    rest.update!(staff_id: duty_staff)

    patch change_schedule_slot_path(duty_at("10:00")), params: { to: "rest" }, as: :json
    assert_response :success
    assert_equal rest_staff, @group.slots_on(@date).find_by!(start_time: Time.zone.parse("08:00"), slot_type: :duty).staff_id,
                 "8:00 の手動の入れ替えは残る"
  end

  test "その時刻にもう必要人数が入っている配置場所は、回す先に出さない" do
    ten = duty_at("10:00")
    other = Staff.create!(name: "見回りの人")
    other_group = RotationGroup.create!(name: "見回り", rotation_type: "single_post", start_time: Time.zone.parse("10:00"),
                                        end_time: Time.zone.parse("11:00"), slot_duration_minutes: 60)
    ScheduleSlot.create!(rotation_group: other_group, staff: other, post: @patrol, work_date: @date, slot_type: :duty,
                         start_time: Time.zone.parse("10:00"), end_time: Time.zone.parse("11:00"))

    get rotation_group_url(@group)
    choices = JSON.parse(css_select("li.place-tag[data-slot-id='#{ten.id}']").first["data-choices"])
    assert_empty choices, "必要人数2の見回りに、休憩中の人と見回りの人の2人が入っているので出さない"

    patch change_schedule_slot_path(ten), params: { to: @patrol.id.to_s }, as: :json
    assert_response :unprocessable_entity
  end

  test "休憩にすると、その人は休憩になり、元の配置場所は「（休憩で空き）」と出る。変更の記録も残る。元に戻せる" do
    slot = duty_at("09:00")
    person = slot.staff
    assert_difference -> { ScheduleChangeLog.count }, 1 do
      patch change_schedule_slot_path(slot), params: { to: "rest" }, as: :json
    end
    assert_response :success
    assert_match "休憩にしました", flash[:notice]
    assert @group.slots_on(@date).find_by!(staff: person, start_time: Time.zone.parse("09:00")).rest?
    assert_not @group.slots_on(@date).exists?(start_time: Time.zone.parse("09:00"), slot_type: :duty), "元の配置場所は空けたまま"

    get rotation_group_url(@group)
    rest_slot = @group.slots_on(@date).find_by!(staff: person, start_time: Time.zone.parse("09:00"))
    assert_select "li.place-tag-changed[data-slot-id='#{rest_slot.id}'][data-changed='1'] .place-change-mark", text: "変更"
    assert_select ".post-board-closed", text: "（休憩で空き）"
    assert_select ".place-gap", count: 0

    get board_rotation_groups_url(post_id: @gate.id)
    assert_select ".post-board .post-board-closed", text: "（休憩で空き）"
    assert_select ".post-board .place-gap", count: 0

    patch change_schedule_slot_path(rest_slot), params: { to: "reset" }, as: :json
    assert_response :success
    assert_empty ScheduleOverride.where(work_date: @date)
    assert_equal person, duty_at("09:00").staff, "自動の配置に戻る"
  end

  test "必要な時間の配置場所へ回せる。その時刻に必要でない配置場所・一日中の配置場所は選べない" do
    ten = duty_at("10:00")
    patch change_schedule_slot_path(ten), params: { to: @allday.id }, as: :json
    assert_response :unprocessable_entity
    eight = duty_at("08:00")
    patch change_schedule_slot_path(eight), params: { to: @patrol.id }, as: :json
    assert_response :unprocessable_entity
    assert_empty ScheduleOverride.where(work_date: @date)

    patch change_schedule_slot_path(ten), params: { to: @patrol.id }, as: :json
    assert_response :success
    moved = @group.slots_on(@date).find_by!(staff: ten.staff, start_time: Time.zone.parse("10:00"))
    assert_equal @patrol, moved.post
    get rotation_group_url(@group)
    assert_select ".post-board-closed", text: "（ほかへ回して空き）"
  end

  test "来る時刻より前のコマは変えられない" do
    late = Staff.create!(name: "遅番")
    @group.add_staff_on!(@date, late, arrival_minute: 10 * 60)
    RotationScheduleGenerator.new(@group, date: @date).call
    slot = @group.slots_on(@date).find_by!(start_time: Time.zone.parse("08:00"), slot_type: :duty)
    slot.update!(staff: late) # 名札の入れ替えで、来る時刻より前に入れた形

    patch change_schedule_slot_path(slot), params: { to: "rest" }, as: :json
    assert_response :unprocessable_entity
    assert_match "10:00から来ます", response.parsed_body["message"]
    assert_empty ScheduleOverride.where(work_date: @date)
  end

  test "［配置から時間割まで作る］では、その日の変更を持ち越さない" do
    patch change_schedule_slot_path(duty_at("09:00")), params: { to: "rest" }, as: :json
    assert ScheduleOverride.exists?(work_date: @date)
    @people.each { |person| person.work_histories.create!(work_date: @date) }
    DailyPlanBuilder.new(date: @date).call
    assert_not ScheduleOverride.exists?(work_date: @date)
  end

  test "休憩中の人が入った配置場所のマスを休憩にすると、その人のローテーションで休憩になり、その時刻は空けたまま。名札の入れ替えはできない" do
    open_slot = ScheduleSlot.find_by!(work_date: @date, post: @patrol, slot_type: :duty)
    person = open_slot.staff
    patch change_schedule_slot_path(open_slot), params: { to: "rest" }, as: :json
    assert_response :success
    assert @group.slots_on(@date).find_by!(staff: person, start_time: Time.zone.parse("10:00")).rest?
    assert_not ScheduleSlot.where(work_date: @date, post: @patrol, slot_type: :duty).exists?, "抜けた時刻はほかの人を自動で入れない"

    get rotation_group_url(@group)
    assert_response :success

    eight = duty_at("08:00")
    other = ScheduleSlot.create!(rotation_group: RotationGroup.find_by!(name: "閉館の見回り"), staff: Staff.create!(name: "別の人"), post: @patrol,
                                 work_date: @date, slot_type: :duty, start_time: eight.start_time, end_time: eight.end_time)
    patch swap_schedule_slot_path(other), params: { target_slot_id: eight.id }, as: :json
    assert_response :unprocessable_entity
    assert_match "入れ替えができません", response.parsed_body["message"]
  end
end
