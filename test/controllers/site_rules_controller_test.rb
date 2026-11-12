require "test_helper"

# 現場のルール: 責任者・管理者が書き、スタッフは共有リンクの画面で読むだけ。
# ほかの現場・ほかの会社のルールは見えない・変えられない
class SiteRulesControllerTest < ActionDispatch::IntegrationTest
  RULES = "・休憩に入るときは無線で班長に伝える\n・持ち場は交代の人が来てから離れる"

  def share_token_for(site)
    Current.set(site:) do
      work_day = WorkDay.for(Date.current)
      work_day.issue_share_token!
      work_day.share_token
    end
  end

  test "管理者は今の現場のルールを書ける" do
    sign_in_as users(:one)
    get edit_site_rule_path
    assert_response :success
    assert_match "共有リンクを知っている人なら誰でも読めます。社外秘のことは書かないでください。", response.body

    patch site_rule_path, params: { site: { rules_text: RULES } }
    assert_redirected_to edit_site_rule_path
    assert_equal RULES, sites(:one).reload.rules_text
  end

  test "現場の責任者も、担当の現場のルールを書ける" do
    sign_in_as users(:two)
    patch site_rule_path, params: { site: { rules_text: RULES } }
    assert_redirected_to edit_site_rule_path
    assert_equal RULES, sites(:one).reload.rules_text
  end

  test "ログインしていないと開けず、書けない" do
    get edit_site_rule_path
    assert_redirected_to new_session_path
    patch site_rule_path, params: { site: { rules_text: "書きかえ" } }
    assert_redirected_to new_session_path
    assert_nil sites(:one).reload.rules_text
  end

  test "責任者は担当でない現場のルールを書けない(今の現場は担当の現場から選ばれる)" do
    sites(:two).update!(rules_text: "現場2のルール")
    sign_in_as users(:two), site: sites(:two)
    get edit_site_rule_path
    assert_no_match "現場2のルール", response.body

    patch site_rule_path, params: { site: { rules_text: "書きかえ" }, site_id: sites(:two).id }
    assert_equal "現場2のルール", sites(:two).reload.rules_text
    assert_equal "書きかえ", sites(:one).reload.rules_text
  end

  test "ほかの会社のルールは見えず、書けない" do
    sites(:other).update!(rules_text: "別の会社のルール")
    sign_in_as users(:one), site: sites(:other)
    get edit_site_rule_path
    assert_no_match "別の会社のルール", response.body

    patch site_rule_path, params: { site: { rules_text: "書きかえ" } }
    assert_equal "別の会社のルール", sites(:other).reload.rules_text
  end

  test "長すぎると保存せず、日本語で知らせる" do
    sign_in_as users(:one)
    patch site_rule_path, params: { site: { rules_text: "あ" * (Site::RULES_MAX + 1) } }
    assert_response :unprocessable_entity
    assert_match "現場のルールは#{Site::RULES_MAX}字までにしてください", response.body
    assert_nil sites(:one).reload.rules_text
  end

  test "1つ前の文章に戻せる(戻す前の文章は、こんどは1つ前の文章として残る)" do
    sign_in_as users(:one)
    patch site_rule_path, params: { site: { rules_text: "はじめのルール" } }
    patch site_rule_path, params: { site: { rules_text: "" } } # 間違えて消した
    assert_nil sites(:one).reload.rules_text

    get edit_site_rule_path
    assert_select "details.rules-previous", text: /はじめのルール/
    patch site_rule_path, params: { restore: 1 }
    assert_equal "はじめのルール", sites(:one).reload.rules_text

    patch site_rule_path, params: { site: { rules_text: "書きかえたルール" } }
    patch site_rule_path, params: { restore: 1 }
    assert_equal "はじめのルール", sites(:one).reload.rules_text
    assert_equal "書きかえたルール", sites(:one).rules_previous_text
  end

  test "時間割の画面の共有リンクのカードから、ルールの画面へ行ける" do
    sign_in_as users(:two)
    get board_rotation_groups_path
    assert_select ".share-box-rules a[href=?]", edit_site_rule_path, text: "ルールを書く"

    sites(:one).update!(rules_text: RULES)
    get board_rotation_groups_path
    assert_select ".share-box-rules a", text: "ルールを直す"
    assert_select ".share-box-rules", text: /最終更新：#{Date.current.month}月#{Date.current.day}日/
  end

  test "共有リンクの画面で、ルールと最終更新日が見られる(ログインなし)" do
    travel_to Time.zone.local(Date.current.year, 11, 12, 9, 0) do
      sites(:one).update!(rules_text: RULES)
    end
    get shared_schedule_path(share_token_for(sites(:one)))
    assert_response :success
    assert_select "details.site-rules" do
      assert_select ".site-rules-title", text: "現場のルール"
      assert_select ".site-rules-updated", text: "最終更新：11月12日"
      assert_select ".site-rules-body p", text: /休憩に入るときは無線で班長に伝える/
      assert_select ".site-rules-body br"
    end
    assert_no_match "社外秘", response.body
  end

  test "ルールが空なら、共有リンクの画面には出さない" do
    get shared_schedule_path(share_token_for(sites(:one)))
    assert_response :success
    assert_select ".site-rules", count: 0
    assert_no_match "現場のルール", response.body
  end

  test "共有リンクの画面には、その現場のルールだけが出る" do
    sites(:two).update!(rules_text: "現場2のルール")
    sites(:other).update!(rules_text: "別の会社のルール")
    sites(:one).update!(rules_text: RULES)
    get shared_schedule_path(share_token_for(sites(:one)))
    assert_no_match "現場2のルール", response.body
    assert_no_match "別の会社のルール", response.body
  end

  test "ルールの中の HTML は、文字のまま出す" do
    sites(:one).update!(rules_text: "<script>alert(1)</script>\n<b>太字</b>")
    get shared_schedule_path(share_token_for(sites(:one)))
    assert_no_match "<script>alert(1)</script>", response.body
    assert_match "&lt;script&gt;alert(1)&lt;/script&gt;", response.body
    assert_select ".site-rules-body b", count: 0

    sign_in_as users(:one)
    patch site_rule_path, params: { site: { rules_text: "ふつうの文" } }
    get edit_site_rule_path
    assert_no_match "<script>alert(1)</script>", response.body
  end

  test "細工した送り方(site が文字列・欄が無い)では落ちず、ルールも消さない" do
    sign_in_as users(:one)
    sites(:one).update!(rules_text: "残すルール")
    patch site_rule_path, params: { site: "x" }
    assert_redirected_to edit_site_rule_path
    patch site_rule_path, params: {}
    assert_redirected_to edit_site_rule_path
    assert_equal "残すルール", sites(:one).reload.rules_text
  end
end
