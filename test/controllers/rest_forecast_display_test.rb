require "test_helper"

# 自動配置画面に、班ごとの休憩の見込みと、偏りを縮める提案が出る
class RestForecastDisplayTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "見込みが各カードに出て、交代の無い班があれば提案が出る" do
    date = Date.current
    a, b = %w[単独A 単独B].map { |name| Post.create!(name:, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: date) } }
    staffs = 4.times.map { |i| Staff.create!(name: "表示#{i + 1}").tap { |s| s.work_histories.create!(work_date: date) } }
    # 単独A 1人(交代なし)・単独B 3人
    WorkDay.create!(site: sites(:one), date:, assignments: { a.id.to_s => [ staffs[0].id ], b.id.to_s => staffs[1..3].map(&:id) })

    get rotation_url
    assert_response :success
    assert_select "[data-post-card='#{a.id}'] .rest-forecast-none", text: /交代なし/
    assert_select "[data-post-card='#{b.id}'] .rest-forecast", text: /休憩の見込み 約67%（3人で1席）/
    assert_select ".rest-suggestion", text: /「単独B」から「単独A」へ移すと/
  end

  test "待機の人の名札に、時間割を作るときに入る班が出て、その班のカードにも名前が出る" do
    date = Date.current
    a, b = %w[単独A 単独B].map { |name| Post.create!(name:, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: date) } }
    staffs = 4.times.map { |i| Staff.create!(name: "待機#{i + 1}").tap { |s| s.work_histories.create!(work_date: date) } }
    # 単独Aと単独Bに1人ずつ、待機が2人 → 1人ずつ休憩要員として入る
    WorkDay.create!(site: sites(:one), date:, assignments: { a.id.to_s => [ staffs[0].id ], b.id.to_s => [ staffs[1].id ] },
                    unassigned_staff_ids: staffs[2..3].map(&:id))

    get rotation_url
    assert_select ".standby-pool-list li", text: /待機3.*→ 「単独A」の休憩要員/
    assert_select ".standby-pool-list li", text: /待機4.*→ 「単独B」の休憩要員/
    assert_select "[data-post-card='#{a.id}'] .standby-members", text: /待機3（休憩要員）/
    assert_select ".relief-mode-note a[href=?]", posts_path(anchor: "relief-mode")

    # 実際に時間割を作っても、名札に出た班へ入る
    RotationScheduleGenerator.call_grouped_by_code(date:, assignments: WorkDay.find_by!(date:).assignments)
    assert_equal [ a.name ], ScheduleSlot.where(work_date: date, staff: staffs[2]).map { |slot| slot.rotation_group.name }.uniq
    assert_equal [ b.name ], ScheduleSlot.where(work_date: date, staff: staffs[3]).map { |slot| slot.rotation_group.name }.uniq
  end

  test "班をまたいで回す現場では、待機の人が休憩回しとして全部の持ち場を回ると分かる" do
    sites(:one).update!(shared_relief: true)
    date = Date.current
    a, b = %w[単独A 単独B].map { |name| Post.create!(name:, rotation_type: "single_post").tap { |p| p.post_activations.create!(active_date: date) } }
    staffs = 3.times.map { |i| Staff.create!(name: "回し#{i + 1}").tap { |s| s.work_histories.create!(work_date: date) } }
    WorkDay.create!(site: sites(:one), date:, assignments: { a.id.to_s => [ staffs[0].id ], b.id.to_s => [ staffs[1].id ] },
                    unassigned_staff_ids: [ staffs[2].id ])

    get rotation_url
    assert_select ".standby-pool-help", text: /休憩回し.*班をまたいで全部の持ち場/
    assert_select ".standby-pool-list li", text: /回し3.*🔁 休憩回し/
  end
end
