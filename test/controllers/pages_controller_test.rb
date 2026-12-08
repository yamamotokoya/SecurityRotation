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

  test "プライバシーポリシーに、トラブル報告で取得する情報・見る人・写真の位置情報の扱いを書いている" do
    get "/privacy"
    assert_includes response.body, "現場の責任者・会社の管理者が書くトラブル報告の区分・起きた日時・場所・中身・写真と、それに書き足すコメント"
    assert_includes response.body, "撮った場所の位置情報（GPS）など写真に付いている情報は消します。元の写真は保存しません"
    assert_includes response.body, "トラブル報告（写真・コメントを含む）を見られるのは、同じ会社の管理者と、その現場の責任者だけで、スタッフやほかの会社の人には見えません。"
    assert_includes response.body, "削除したトラブル報告（写真・コメントを含む）も、サーバーのバックアップには、一定の期間残ります。"
  end

  test "プライバシーポリシーの閲覧の数に、法人プランのご案内(/for-company)も入れている" do
    get "/privacy"
    assert_includes response.body, "紹介ページ・現場の手引き（記事）・法人プランのご案内（会社でのご検討用の資料）・申し込みの画面を見た人の数"
  end

  test "プライバシーポリシーの数える対象に、無料のひな形のダウンロードも入れている" do
    get "/privacy"
    assert_includes response.body, "無料のひな形（エクセル）をダウンロードした人の数を、日ごとに数えています"
  end

  test "プライバシーポリシーに、上限の案内を出した回数だけを数えることを書いている" do
    get "/privacy"
    assert_includes response.body, "日ごと・案内の種類ごとに何回出したかだけを数えています。ログインしている人の画面でも、数えるのは回数だけで、どの会社・どの人に出したかは残しません"
  end

  test "プライバシーポリシーに、使ってみてのアンケートの扱いと、運営者あての知らせを受け取るメール(Gmail)を書いている" do
    get "/privacy"
    assert_includes response.body, "名前や会社名を出さずに紹介ページに載せてよいか・くわしく聞くためにメールで連絡してよいかの選択"
    assert_includes response.body, "送った人のメールアドレス・会社名・送った日時・そのときのプランの状態・申し込みから何日目か・お試し期間を延長したかとあわせて保存します"
    assert_includes response.body, "ユーザーを削除しても答えは残り（送った人のメールアドレスも残ります）、会社を削除すると消えます"
    assert_includes response.body, "載せるのは現場の種類・人数と一言までです（名前・会社名・メールアドレスは載せません）"
    assert_includes response.body, "運営者あての知らせの受け取り: Google LLC（Gmail。法人プランの申し込みと、使ってみてのアンケートの知らせを受け取ります。"
    assert_includes response.body, "Stripe, Inc.・Resend, Inc.・Google LLC は米国の事業者です。"
    assert_includes response.body, "リンクに付いた印（utm_source・utm_content。どのSNS・どの投稿から来たかの目印）"
    assert_includes response.body, "改定日: 2026年12月8日"
  end

  test "利用規約に、お試し期間(14日目の終わり)・アンケートでの延長(1回・期間中だけ)・お試しのあとの法人の機能の扱いを書く" do
    get "/terms"
    assert_includes response.body, "登録した日を1日目として14日目の終わり（日本時間）まで、法人プランと同じ範囲"
    assert_includes response.body, "登録した日を1日目として28日目の終わり（日本時間）まで延長します。延長は1つのアカウント（会社）につき1回までで、お試し期間が終わったあとの回答では延長しません。"
    assert_includes response.body, "お試し期間中に追加した現場・ログインできる人・トラブル報告などのデータは削除しませんが、法人プランを契約するまで利用できません。"
    assert_includes response.body, "2026年11月20日の改定より前に登録した利用者のお試し期間は、登録したときの決まりのとおり登録から30日間とし、アンケートによる延長はありません。"
    assert_includes response.body, "改定日: 2026年12月8日"
  end

  test "利用規約・特定商取引法の表記: 料金は法人と無料。個人プランは 2026-12-08 より前の申し込みだけ据え置きと書く" do
    get "/terms"
    assert_includes response.body, "法人プランを契約しない限り、無料プラン（1日・1現場の出勤スタッフは#{Organization::FREE_ATTENDANCE_LIMIT}人まで"
    assert_includes response.body, "2026年12月8日をもって新しい申し込みの受け付けを終了しました。それより前に申し込み、支払い中の利用者は、解約するまで同じ内容で利用できます。"
    assert_not_includes response.body, "個人プランへの登録が必要です"
    get "/tokushoho"
    assert_includes response.body, "2026年12月8日に新しいお申し込みの受け付けを終了しました"
    assert_includes response.body, "法人プラン: クレジットカード（決済サービス Stripe）または請求書"
    assert_not_includes response.body, "初年度"
    assert_not_includes response.body, "お試し期間（アンケートに答えて延長したときは、延長したお試し期間）が終わった日"
  end

  test "特定商取引法の表記の所在地と、プライバシーポリシーのお問い合わせに、送信者の住所を出す" do
    get tokushoho_url
    assert_includes response.body, Rails.application.config.x.sender_address
    get privacy_url
    assert_includes response.body, "住所: #{Rails.application.config.x.sender_address}"
  end
end
