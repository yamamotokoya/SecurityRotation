require "test_helper"

class PagesControllerTest < ActionDispatch::IntegrationTest
  test "利用規約などはログインしなくても見られる" do
    %w[/terms /privacy /tokushoho].each do |path|
      get path
      assert_response :success, path
    end
  end

  test "問い合わせ先は運営のアドレスで、個人の Gmail を出さない" do
    [ root_url, privacy_url, tokushoho_url ].each do |url|
      get url
      assert_select "a[href=?]", "mailto:support@rotepon.com", { minimum: 1 }, url
      assert_no_match(/gmail\.com/, response.body, url)
    end
  end

  test "利用規約などに、埋め忘れの【 】や下書きの注意が残っていない" do
    %w[/terms /privacy /tokushoho].each do |path|
      get path
      assert_not_includes response.body, "【", path
      assert_not_includes response.body, "下書き", path
    end
  end

  test "プライバシーポリシーに、退職として削除したスタッフの出勤の記録が残ることを書いている" do
    get "/privacy"
    assert_includes response.body, "名簿から「退職」として削除したスタッフの出勤の記録（氏名・社員番号・区分・所属先・退職日）は、出勤簿のために残ります"
  end

  test "プライバシーポリシーに、スタッフからの報告で取得する情報と、見られる人を書いている" do
    get "/privacy"
    assert_includes response.body, "スタッフが共有リンクの画面から送る報告の本文、任意で書いた名前、どの日の共有リンクから送られたか（日付）、送信元の IP アドレス（いたずらを防ぐためだけに使います。報告の記録には IP アドレスを変換した値で保存し、30日で消します。サーバーの通信記録とバックアップには、一定の期間、IP アドレスが残ります）"
    assert_includes response.body, "届いた報告（本文と任意の名前）を見られるのは、その現場の責任者と会社の管理者だけで、ほかのスタッフには見えません。運営者は、本サービスの保守や障害への対応に必要な範囲で見ることがあります。"
  end
end
