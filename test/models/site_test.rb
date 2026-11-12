require "test_helper"

class SiteTest < ActiveSupport::TestCase
  test "現場のルールは改行をそろえ、空白だけなら空にする" do
    site = sites(:one)
    site.update!(rules_text: "・無線は2ch\r\n・休憩は交代で  ")
    assert_equal "・無線は2ch\n・休憩は交代で", site.rules_text
    site.update!(rules_text: "  \n ")
    assert_nil site.rules_text
  end

  test "現場のルールは3000字まで" do
    site = sites(:one)
    site.rules_text = "あ" * 3000
    assert site.valid?
    site.rules_text = "あ" * 3001
    assert_not site.valid?
    assert_includes site.errors.full_messages, "現場のルールは3000字までにしてください"
  end

  test "最終更新はルールの文章を変えたときだけ動き、1つ前の文章を残す" do
    site = sites(:one)
    travel_to Time.zone.local(2026, 11, 1, 9, 0) do
      site.update!(rules_text: "はじめ")
    end
    assert_equal Date.new(2026, 11, 1), site.rules_updated_at.to_date
    assert_nil site.rules_previous_text

    travel_to Time.zone.local(2026, 11, 5, 9, 0) do
      site.update!(name: "名前だけ変える")
      site.update!(rules_text: "はじめ") # 同じ文章
    end
    assert_equal Date.new(2026, 11, 1), site.reload.rules_updated_at.to_date

    travel_to Time.zone.local(2026, 11, 12, 9, 0) do
      site.update!(rules_text: "つぎ")
    end
    assert_equal Date.new(2026, 11, 12), site.reload.rules_updated_at.to_date
    assert_equal "はじめ", site.rules_previous_text
  end
end
