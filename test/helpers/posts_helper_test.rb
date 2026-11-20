require "test_helper"

class PostsHelperTest < ActionView::TestCase
  include ApplicationHelper

  def skulls(burden) = Nokogiri::HTML5.fragment(burden_skulls(Post.new(burden:)).to_s)

  test "負担度をドクロの数で出す(半分は半分の印)" do
    { 1 => [ 1, 0 ], 1.5 => [ 1, 1 ], 2 => [ 2, 0 ], 2.5 => [ 2, 1 ], 3 => [ 3, 0 ] }.each do |burden, (whole, half)|
      html = skulls(burden)
      assert_equal whole + half, html.css("svg").size, "負担度 #{burden}"
      assert_equal half, html.css(".burden-skull-half").size, "負担度 #{burden}"
      label = "負担度 #{burden_text(burden)}"
      assert_equal [ label, label, "img" ], %w[aria-label title role].map { |name| html.at_css(".burden-skulls")[name] }
    end
  end

  test "設定していない配置場所には何も出さない" do
    assert_nil burden_skulls(Post.new(burden: nil))
  end

  test "ドクロの前に「負担度」と書く(見出しのある所では書かない)" do
    assert_equal "負担度", skulls(2).at_css(".burden-skulls-word").text
    assert_nil Nokogiri::HTML5.fragment(burden_skulls(Post.new(burden: 2), word: false).to_s).at_css(".burden-skulls-word")
  end

  test "負担度の書き方と選択肢" do
    assert_equal %w[1 1.5 2 2.5 3], Post::BURDENS.map { |value| burden_text(value) }
    assert_equal [ "設定しない", "" ], burden_options.first
    assert_equal 6, burden_options.size
  end
end
