require "test_helper"

# 配置の画面で、出勤している人の名札は、配置場所のカード・班の待機の欄・「待機（休憩を回す人）」の欄の
# どこかに1回だけ出る。名札をドラッグで動かしても(drag_controller.js と同じパラメータで PATCH)、消えたり二重に出たりしない
class StandbyTagsTest < ActionDispatch::IntegrationTest
  setup do
    # ここでは「ローテーションごと・配置場所ごとに付ける」(Site#shared_relief 切)の現場として確かめる(標準の「現場全体」は shared_relief_standard_test)
    Site.update_all(shared_relief: false)
    sites(:one).reload
    sign_in_as users(:one)
    @date = Date.current
  end

  def group(code, names, minutes: 30)
    posts = names.map do |name|
      Post.create!(name:, rotation_type: "multi_post", rotation_group_code: code, required_count: 1)
        .tap { |post| post.post_activations.create!(active_date: @date) }
    end
    RotationGroup.create!(name: code, rotation_type: "multi_post", start_time: Time.zone.parse("08:00"),
                          end_time: Time.zone.parse("17:00"), slot_duration_minutes: minutes)
    posts
  end

  def single(name, type: "single_post") = Post.create!(name:, rotation_type: type, required_count: 1).tap { |p| p.post_activations.create!(active_date: @date) }

  def staff(name) = Staff.create!(name:).tap { |s| s.work_histories.create!(work_date: @date) }

  def page = Nokogiri::HTML(response.body)

  # 名札が出ている欄(data-drag-id)の一覧。同じ人が2つの欄に出ていれば2つ返る
  def lists_of(staff) = page.css("li[data-staff-id='#{staff.id}']").map { |li| li.ancestors("ul[data-drag-id]").first["data-drag-id"] }

  def assert_every_tag_once(staffs)
    get rotation_url
    assert_response :success
    staffs.each { |s| assert_equal 1, lists_of(s).size, "#{s.name}さんの名札は1回だけ出る(#{lists_of(s).inspect})" }
  end

  def drag!(staff, from, to, target: nil)
    patch rotation_path, params: { slot_id: staff.id, staff_id: staff.id, target_slot_id: target&.id, from_id: from, to_id: to, cascade: true }, as: :json
    assert_response :success
  end

  # 1人で待機へ移すと必要人数を割る配置場所は移せない(RotationsController)ので、移す前に応援を1人足しておく
  def add_helper!(post)
    helper = staff("応援#{post.name}")
    work_day = WorkDay.find_by!(site: sites(:one), date: @date)
    work_day.update!(assignments: work_day.assignments.merge(post.id.to_s => work_day.assignments[post.id.to_s] + [ helper.id ]))
    @everyone << helper
  end

  def standby_list_of(post) = page.at_css("[data-post-card='#{post.id}']").ancestors(".cluster-card, .post-card-solo").first
    .at_css("ul[data-drag-id^='standby:']")["data-drag-id"]

  def setup_day(fixed: false)
    @east = group("東班", %w[東1 東2])
    @west = group("西班", %w[西1 西2])
    @solo = single("単独C")
    @fixed = single("モニター室", type: "fixed") if fixed
    posts = [ *@east, *@west, @solo, @fixed ].compact
    @keepers = posts.to_h { |post| [ post, staff("持ち場#{post.name}") ] }
    @waiting = 4.times.map { |i| staff("待機#{i + 1}") }
    WorkDay.create!(site: sites(:one), date: @date, assignments: @keepers.to_h { |post, s| [ post.id.to_s, [ s.id ] ] },
                    unassigned_staff_ids: @waiting.map(&:id))
    @everyone = @keepers.values + @waiting
  end

  test "班で回す班・単独の配置場所の人を待機の欄へ移しても、ほかの人の名札は消えない" do
    setup_day(fixed: true)
    [ @east.first, @solo, @fixed ].each do |post|
      get rotation_url
      mover = @keepers[post]
      add_helper!(post)
      drag!(mover, post.id.to_s, standby_list_of(@west.first))
      assert_every_tag_once(@everyone)
    end
  end

  test "班をまたぐ休憩回し(Site#shared_relief オン)の日も、配置場所が空いたとき名札は消えない" do
    sites(:one).update!(shared_relief: true)
    setup_day
    add_helper!(@east.first)
    get rotation_url
    mover = @keepers[@east.first]
    drag!(mover, @east.first.id.to_s, "unassigned")
    assert_every_tag_once(@everyone)
  end
end
