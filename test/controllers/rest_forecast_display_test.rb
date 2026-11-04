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
end
