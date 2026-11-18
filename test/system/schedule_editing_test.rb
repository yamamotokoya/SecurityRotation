require "application_system_test_case"

# 時間割の［直す］の操作を、本物のブラウザで1回ずつ試す(画面の JS・フォームからサーバーまで届いて、表が変わること)。
# 名札を押しての入れ替え・2人の1日の入れ替え・✎ からの例外配置・交代時間の変更。
# 見た目(クラス名・入れ子)を変えたときに、操作が黙って届かなくなるのを防ぐ
class ScheduleEditingTest < ApplicationSystemTestCase
  setup do
    @user = users(:one)
    # ログインした直後に開く現場(ApplicationController#set_site と同じ決め方)に、班・配置場所・スタッフを作る
    Current.site = @user.accessible_sites.order(:id).first
    @date = Date.current
    ScheduleSlot.delete_all
    @gate = post_named("正面ゲート")
    @desk = post_named("受付")
    @group = RotationGroup.create!(name: "正面", rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("10:00"), slot_duration_minutes: 60).tap { |g| g.posts << [ @gate, @desk ] }
    @ito, @suzuki, @takahashi = %w[伊藤 鈴木 高橋].map { |n| Staff.create!(name: n) }
    @gate8 = slot(@ito, "08:00", "09:00", post: @gate)
    @desk8 = slot(@suzuki, "08:00", "09:00", post: @desk)
    @rest8 = slot(@takahashi, "08:00", "09:00", type: :rest)
    @gate9 = slot(@takahashi, "09:00", "10:00", post: @gate)
    @desk9 = slot(@ito, "09:00", "10:00", post: @desk)
    @rest9 = slot(@suzuki, "09:00", "10:00", type: :rest)

    log_in_as @user
    visit rotation_group_path(@group)
    click_button "直す"
    assert_selector ".schedule-page.is-editing"
  end

  def post_named(name)
    Post.create!(name:, rotation_type: "single_post", required_count: 1).tap { |p| p.post_activations.create!(active_date: @date) }
  end

  def slot(staff, from, to, post: nil, type: :duty)
    @group.schedule_slots.create!(staff:, post:, slot_type: type, work_date: @date,
                                  start_time: Time.zone.parse(from), end_time: Time.zone.parse(to))
  end

  def tag(slot) = find("li.place-tag[data-slot-id='#{slot.id}']")

  test "名札を押して、相手の名札を押すと入れ替わる" do
    tag(@gate8).click
    assert_selector "li.place-tag.tap-swap-selected[data-slot-id='#{@gate8.id}']"
    tag(@desk8).click

    assert_no_selector ".tap-swap-selected" # 入れ替えたあと読み込み直される
    assert_equal @suzuki.id, @gate8.reload.staff_id
    assert_equal @ito.id, @desk8.reload.staff_id
  end

  test "「この班の人」の名前を2人押すと、2人の1日の担当が丸ごと入れ替わる" do
    find("li.matrix-person[data-staff-id='#{@ito.id}']").click
    accept_confirm { find("li.matrix-person[data-staff-id='#{@suzuki.id}']").click }

    assert_no_selector ".tap-swap-selected"
    assert_equal @suzuki.id, @gate8.reload.staff_id
    assert_equal @ito.id, @rest9.reload.staff_id
  end

  test "名札の ✎ から、その時間だけ休憩にできる" do
    within tag(@gate8) do
      find(".override-editor summary").click
      find("select[name=post_id]").select("休憩にする")
    end

    assert_selector "li.place-tag-override[data-staff-id='#{@ito.id}'] .place-override-mark", text: "例外"
    assert @group.overrides_on(@date).exists?(staff: @ito, slot_type: :rest)
  end

  test "時刻のマスの分数を変えると、そのコマだけ交代の間隔が変わる" do
    within find(".place-matrix-table tbody tr", text: "08:00", match: :first) do
      find("input[name=slot_duration_minutes]").fill_in(with: "30")
      find(".time-slot-edit-form button[type=submit]").click
    end

    assert_selector ".place-matrix-table .time-start", text: "08:30"
  end
end
