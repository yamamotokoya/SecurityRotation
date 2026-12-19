require "test_helper"
require_relative "../test_helpers/shared_spot_site_helper"

# 人ごとの表で、ローテーションの見出しの下には、そのローテーションの配置場所の人だけが並ぶ
# (全体の休憩回しの人は、右端の「全体の休憩回し」に並ぶ)。
# 本番 2026-12-02: 弁天の配置場所の人が池門の見出しの下に並び、マスがすべて「弁天へ」となって、表がごちゃごちゃに見えた
class PersonBoardRotationColumnsTest < ActionDispatch::IntegrationTest
  include SharedSpotSiteHelper

  setup do
    ScheduleSlot.delete_all # fixture のコマは除いて見る
    @date = Date.current
    sign_in_as users(:one)
    build_shared_spot_site(@date)
    assert DailyPlanBuilder.new(date: @date).call.success?
  end

  # 見出し(ローテーションの名前)ごとの、並んでいる人のID
  def columns_by_heading
    get board_rotation_groups_url(view: "person")
    assert_response :success
    headings = css_select(".person-group").map { |th| [ th.at_css(".person-group-name").text.strip, th["colspan"].to_i ] }
    ids = css_select(".person-staff").map { |th| th["data-staff-id"].to_i }
    headings.each_with_object({}) { |(name, span), result| result[name] = ids.shift(span) }
  end

  def assert_columns_by_rotation
    columns = columns_by_heading
    regulars = regulars_by_group(@date)
    relievers = SharedReliefScheduler.shared_reliever_ids(Current.site.id, @date)
    regulars.each do |group, ids|
      assert_equal ids.sort, columns.fetch(group.name).sort, "「#{group.name}」の見出しの下は、#{group.name}の配置場所の人だけ"
    end
    assert_equal relievers.sort, columns.fetch("全体の休憩回し").sort, "待機の人は全員、全体の休憩回しの列"
  end

  # 配置場所の人の列に出る札(以前の「◯◯へ」。2026-12-19 に外した)
  def other_rotation_tags_of_regulars
    ids = css_select(".person-staff").map { |th| th["data-staff-id"].to_i }
    regular_ids = regulars_by_group(@date).values.flatten
    css_select(".person-table tbody tr").flat_map do |tr|
      tr.css("td").each_with_index.select { |_, i| regular_ids.include?(ids[i]) }.flat_map { |td, _| td.css(".person-cell-group").map(&:text) }
    end
  end

  test "全体で回す日の人ごとの表で、ローテーションの見出しの下には、そのローテーションの配置場所の人だけが並ぶ" do
    assert_columns_by_rotation
    assert_empty other_rotation_tags_of_regulars, "配置場所の人のマスに、ほかのローテーションの札が出ない"
  end

  test "配置場所の人がほかのローテーションの配置場所へ1コマ回っても、自分のローテーションの見出しの下に並ぶ" do
    # 弁天の配置場所の人の1コマを、池門の配置場所へ手動で回した形にする
    staff_id = regulars_by_group(@date)[@benten].first
    slot = ScheduleSlot.where(work_date: @date, staff_id:, rotation_group_id: @benten.id).find(&:duty?)
    slot.update!(rotation_group: @ike, post: @regular_posts[@ike].last)

    assert_columns_by_rotation
    assert_empty other_rotation_tags_of_regulars, "回ったコマにも「池門へ」の札は出さない(行が高くなり、長いコマに見えるため)"
  end
end
