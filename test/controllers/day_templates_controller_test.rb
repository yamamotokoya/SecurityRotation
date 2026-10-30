require "test_helper"

class DayTemplatesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    PostActivation.delete_all
    @gate = Post.create!(name: "ひな形正門", required_count: 1, rotation_type: "single_post")
    @lot = Post.create!(name: "ひな形駐車場", required_count: 1, rotation_type: "single_post")
    @extra = Post.create!(name: "ひな形臨時", required_count: 1, rotation_type: "single_post")
  end

  def active_ids_on(date) = PostActivation.where(active_date: date).pluck(:post_id).sort

  test "今日の必要な配置場所をひな形に保存し、明日に適用すると置き換わる" do
    [ @gate, @lot ].each { |p| p.post_activations.create!(active_date: Date.current) }
    @extra.post_activations.create!(active_date: Date.tomorrow)

    post day_templates_path, params: { day_template: { name: "平日" } }
    template = DayTemplate.find_by!(name: "平日")
    assert_equal [ @gate.id, @lot.id ].sort, template.post_ids.sort

    patch work_date_path, params: { shift: "next" }
    post apply_day_templates_path, params: { day_template_id: template.id }
    assert_equal [ @gate.id, @lot.id ].sort, active_ids_on(Date.tomorrow), "臨時は外れ、ひな形の2カ所になる"
    assert_equal [ @gate.id, @lot.id ].sort, active_ids_on(Date.current), "今日はそのまま"

    get posts_path
    assert_response :success
    get day_templates_path
    assert_match "ひな形正門", response.body
  end

  test "指定日からコピーすると、編集中の日付の必要な配置場所が置き換わる" do
    @extra.post_activations.create!(active_date: Date.yesterday)
    @gate.post_activations.create!(active_date: Date.current)

    post copy_from_date_day_templates_path, params: { source_date: Date.yesterday.iso8601 }
    assert_equal [ @extra.id ], active_ids_on(Date.current)
    assert_equal [ @extra.id ], active_ids_on(Date.yesterday)
  end

  test "ひな形の名前変更と削除" do
    template = DayTemplate.create!(name: "イベント日", post_ids: [ @gate.id ])
    patch day_template_path(template), params: { day_template: { name: "花火大会" } }
    assert_equal "花火大会", template.reload.name

    delete day_template_path(template)
    assert_not DayTemplate.exists?(template.id)
    assert Post.exists?(@gate.id)
  end
end
