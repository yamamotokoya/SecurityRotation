require "test_helper"

# 時間割の人ごとの表から送るフォーム・入れ替えが、本番と同じ CSRF の確かめ(per_form_csrf_tokens)を通るか。
# 人ごとの表の選ぶ欄は、押したマスに合わせて JS が送り先を書き換えるので、送り先ごとのトークンだと合わず 422 になっていた
# (共通のトークンを入れて直した)。テストでは CSRF の確かめは切ってあるので、ここだけ入れて流す
class ScheduleEditCsrfTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one) # 現場の切り替えも送るので、CSRF の確かめを入れる前に
    @forgery = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    @date = Date.current
    ScheduleSlot.delete_all
    @gate = Post.create!(name: "正面ゲート", rotation_type: "single_post", required_count: 1).tap { |p| p.post_activations.create!(active_date: @date) }
    @group = RotationGroup.create!(name: "正面", rotation_type: "single_post", start_time: Time.zone.parse("08:00"),
                                   end_time: Time.zone.parse("10:00"), slot_duration_minutes: 60)
    @group.post_ids = [ @gate.id ]
    @staffs = %w[伊藤 鈴木].map { |n| Staff.create!(name: n) }
    @group.set_staffs_on!(@date, @staffs.map(&:id))
    RotationScheduleGenerator.new(@group, date: @date).call
  end

  teardown { ActionController::Base.allow_forgery_protection = @forgery }

  def page_token(selector)
    css_select(selector).first.at_css("input[name=authenticity_token]")["value"]
  end

  test "人ごとの表の選ぶ欄のトークンで、書き換えた送り先(例外配置)へ送れる" do
    get board_rotation_groups_url
    assert_response :success
    token = page_token("form.person-edit-form")
    staff = @group.slots_on(@date).find_by!(start_time: Time.zone.parse("08:00"), slot_type: :duty).staff

    patch set_staff_override_rotation_group_path(@group),
          params: { authenticity_token: token, staff_id: staff.id, start_time: "08:00", post_id: "rest", fill_original: "0",
                    return_to: board_rotation_groups_path(view: "person") }
    assert_redirected_to board_rotation_groups_path(view: "person")
    assert @group.overrides_on(@date).find_by(staff:).rest?
  end

  test "人ごとの表の時刻のマスの欄(コマの長さ)のトークンで送れる" do
    get board_rotation_groups_url
    template = css_select("th[data-edit-time='08:00'] template.person-time-forms").first
    form = Nokogiri::HTML5.fragment(template.inner_html).at_css("form")
    patch form["action"], params: { authenticity_token: form.at_css("input[name=authenticity_token]")["value"],
                                    start_time: "08:00", slot_duration_minutes: 30, return_to: board_rotation_groups_path(view: "person") }
    assert_redirected_to board_rotation_groups_path(view: "person")
  end

  test "人ごとの表の入れ替え(マスどうし)は、画面の csrf-token で送れる" do
    get board_rotation_groups_url
    token = css_select("meta[name=csrf-token]").first["content"]
    a, b = @group.slots_on(@date).where(start_time: Time.zone.parse("08:00")).order(:id).to_a
    patch swap_schedule_slot_path(a), params: { target_slot_id: b.id }.to_json,
                                      headers: { "Content-Type" => "application/json", "X-CSRF-Token" => token }
    assert_response :success
  end

  test "トークンが無いと送れない(確かめが効いていることの確認)" do
    patch set_staff_override_rotation_group_path(@group), params: { staff_id: @staffs.first.id, start_time: "08:00", post_id: "rest" }
    assert_response :unprocessable_entity
  end
end
