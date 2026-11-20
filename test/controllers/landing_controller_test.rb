require "test_helper"

class LandingControllerTest < ActionDispatch::IntegrationTest
  test "ログインしていない人が / を開くと紹介ページが出る" do
    get root_url
    assert_response :success
    assert_select "h1", text: /毎朝の配置決めも、休憩回しも。もう、頭を悩ませない。/
    assert_select "section#price h2", text: /まずは、1つの現場から始めてみませんか？/
    assert_select "h2", text: "よくある質問"
    assert_select "meta[property='og:url'][content='https://app.rotepon.com/']"
    assert_select "meta[name='description']"
    # 料金は Organization の定数から出す
    assert_includes response.body, "月#{Organization::MONTHLY_PRICE_YEN}"
    assert_includes response.body, "月9,800"
    assert_includes response.body, "98,000円"
    assert_includes response.body, "88,200円"
    assert_includes response.body, "#{Organization::FREE_ATTENDANCE_LIMIT}人</strong>まで"
    assert_includes response.body, "#{Organization::PERSONAL_ATTENDANCE_LIMIT}人</strong>まで"
    # 申し込み・ログイン・規約へのリンク
    assert_select "a[href='#{signup_path}']", minimum: 1
    assert_select "a[href='#{new_session_path}']", minimum: 1
    assert_select "a[href='#{apply_path(type: "corporate")}']", minimum: 1
    assert_select "a[href='#{terms_path}']"
    assert_select "a[href='#{privacy_path}']"
    assert_select "a[href='#{tokushoho_path}']"
  end

  test "紹介ページでは古い呼び方(隊員・ポスト・循環グループ・巡回順)を使わない" do
    get root_url
    %w[隊員 ポスト 循環グループ 巡回順].each do |word|
      assert_not_includes response.body, word
    end
  end

  test "ログインの記録が古くて使えないときも、紹介ページが出る" do
    user = users(:one)
    sign_in_as user
    user.sessions.destroy_all
    get root_url
    assert_response :success
    assert_select "h1", text: /もう、頭を悩ませない/
  end

  test "ログイン中の人が / を開くと、今まで通り配置画面が出る" do
    sign_in_as users(:one)
    get root_url
    assert_response :success
    assert_select ".lp-catch", count: 0
    assert_select "body.lp", count: 0
  end

  test "個人の申し込みが閉じているときは、法人の申し込みと「準備中」を出し、/signup へのリンクは出さない" do
    Rails.env.stub(:production?, true) do
      get root_url
    end
    assert_response :success
    assert_select "a[href='#{signup_path}']", count: 0
    assert_select ".lp-cta a[href='#{apply_path(type: "corporate")}']", text: "法人プランの申し込み"
    assert_includes response.body, "個人の申し込みは準備中です"
  end

  test "本番でも個人の申し込みを開けたら(SIGNUP_ENABLED)、紹介ページに「無料で試す」が出る" do
    Rails.env.stub(:production?, true) do
      ENV["SIGNUP_ENABLED"] = "1"
      get root_url
    ensure
      ENV.delete("SIGNUP_ENABLED")
    end
    assert_response :success
    assert_select ".lp-cta a[href='#{signup_path}']", text: "#{Organization.trial_label}無料で試す"
    # 「勝手に請求されない」とだけ言い、「自動課金なし」とは書かない(お試し中にカードを登録した人は、お試しのあと支払いが始まる)
    assert_select ".lp-cta .lp-cta-note", text: "カードの登録はいりません・お試しのあと勝手に請求されません"
    assert_not_includes response.body, "自動課金"
    assert_not_includes response.body, "個人の申し込みは準備中です"
  end

  test "紹介ページの上の「料金」から、料金の欄へ飛べる" do
    get root_url
    assert_select ".lp-nav a[href='#price']", text: "料金"
    assert_select "section#price .lp-eyebrow", count: 0
    assert_select "section#price h2", text: /1つの現場から/
  end

  test "紹介ページの上のメニューに「できること」があり、ロゴはページの中に書いた図で出す" do
    get root_url
    assert_select ".lp-nav a[href='#features']", text: "できること"
    assert_select "section#features h2", text: "ローテポンでできること"
    assert_select ".lp-nav .lp-logo svg.lp-logo-mark rect", count: 9
    assert_select ".lp-plan-main .lp-plan-flag", text: "おすすめ"
  end

  test "紹介ページの「できること」の1番目に、スタッフの評価 S〜D を考えた自動配置を大きく出す" do
    get root_url
    assert_select "section#features .lp-feature-main h3", text: /人の経験や能力を考えて、配置を自動で作る/
    assert_select ".lp-feature-main .lp-feature-lead", text: /スタッフの評価（S〜D）・資格・一緒にできない組み合わせを考えて割り振ります/
    assert_select ".lp-feature-main .lp-feature-lead", text: /大切な持ち場には経験のある人を優先し、2人以上の配置場所が新人だけにならないように組みます/
    %w[S A B C].each do |grade|
      assert_select ".lp-feature-main .lp-assign .lp-level", text: grade
    end
    # D は見本の名札には出さず、凡例で「責任者が付ける」と添える
    assert_select ".lp-feature-main .lp-assign .lp-level", text: "D", count: 0
    assert_select ".lp-feature-main .lp-level-legend dd", text: "要注意（責任者が付ける）"
    assert_select ".lp-feature-main .lp-level-legend dd", text: "班のリーダーを任せられる"
    assert_select ".lp-feature-main .lp-reason", text: "A以上が1人要る配置場所なので、A の鈴木さんを選択"
    assert_select ".lp-feature-main .lp-reason", text: "重要な配置場所なので、評価の高い順に S の山本さんを選択"
    # 見本の組み合わせは標準の方針で配置した結果と同じ(正面入口=S+B、搬入口=A+C)
    assert_select ".lp-feature-main .lp-assign li:nth-child(1) .lp-level", text: /\A[SB]\z/, count: 2
    assert_select ".lp-feature-main .lp-assign li:nth-child(2) .lp-level", text: /\A[AC]\z/, count: 2
    assert_select ".lp-feature-main .lp-mock-note", text: /評価は責任者だけが見られます/
    assert_select ".lp-hero .lp-hero-checks li", text: "経験や評価に合わせて配置を自動で決める"
    # 前の言い方(信頼の3段階)は使わない
    assert_not_includes response.body, "信頼"
    assert_not_includes response.body, "任せられる・ふつう・要注意"
    # 一緒にできない組み合わせの言い方は変えない
    assert_includes response.body, "自動で配置するとき、一緒にできない2人は同じ配置場所に入れません"
    assert_not_includes response.body, "相性"
  end

  test "評価の詳しい決まり4つは消さずに、開閉できる「評価の仕組みを見る」の中に入れる" do
    get root_url
    # 最初は閉じていて、押すと開けると分かる札を出す
    assert_select ".lp-feature-main details.lp-detail:not([open])", count: 1
    assert_select ".lp-feature-main details.lp-detail > summary.lp-detail-toggle .lp-detail-open", text: "評価の仕組みを見る"
    assert_select ".lp-feature-main details.lp-detail > summary.lp-detail-toggle .lp-detail-close", text: "閉じる"
    assert_select ".lp-feature-main details.lp-detail .lp-points li", count: 4
    assert_select ".lp-feature-main .lp-points", count: 1
    [ "A・B・C は、出勤の記録から自動で", "S と D は、責任者が手動で付ける",
      "配置場所ごとに、必要な条件を決めておける", "資格と、一緒にできない組み合わせも守る" ].each do |title|
      assert_select "details.lp-detail .lp-points li > b", text: title
    end
    # 日数は例で、現場ごとに決められる(説明の中の太字は文の中で強調するだけ)
    assert_select "details.lp-detail .lp-points span b", text: "何日で上がるかは、現場ごとに自由に決められます"
    # 右の見本と凡例は残し、作った人の欄と重なるひとことの引用は出さない
    assert_select ".lp-feature-main .lp-mock-main .lp-level-legend"
    assert_select ".lp-feature-voice", count: 0
    assert_select "blockquote", count: 0
  end

  test "よくある質問に、経験の浅い人とベテランの組み合わせと、評価が本人に見えるかを載せる" do
    get root_url
    assert_select ".lp-faq dt", text: "経験の浅い人とベテランの組み合わせも考えてくれますか？"
    assert_select ".lp-faq dt", text: "スタッフへの評価は、スタッフ本人に見えますか？"
    assert_select ".lp-faq dd", text: /\A見えません。S〜D の評価は/
  end

  test "ファーストビューは、責任者の負担が減ることを先に言い、チェックの3点を出す" do
    get root_url
    assert_select ".lp-hero .lp-sub-lead", text: "交代制の現場に特化した、配置・休憩の時間割の自動作成サービス。"
    assert_select ".lp-hero .lp-sub", text: "経験・能力・資格・一緒にできない組み合わせを考えて、スタッフの配置と休憩の時間割を自動で作ります。毎日の段取りにかかる時間を減らし、責任者が本来の仕事に集中できるようにします。"
    assert_select ".lp-hero .lp-hero-checks li", count: 3
    assert_select ".lp-hero .lp-hero-checks li svg.lp-check", count: 3
    assert_select ".lp-hero .lp-hero-checks li", text: "休憩の偏りを事前にチェック"
    assert_select ".lp-hero .lp-hero-checks li", text: "スタッフへの共有はリンクを送るだけ"
    # 業種の札と、時間割・スマホの見本は残す
    assert_select ".lp-hero .lp-industries", text: /交代制の現場に/
    assert_select ".lp-hero .lp-sheet .lp-sheet-grid"
    assert_select ".lp-hero .lp-phone"
  end

  test "悩みは4つをアイコン付きのカードで出し、ローテポンに任せる呼びかけで締める" do
    get root_url
    assert_select "h2", text: "こんな悩み、毎日のようにありませんか？"
    assert_select ".lp-grid2 .lp-pain", count: 4
    assert_select ".lp-grid2 .lp-pain svg.lp-icon", count: 4
    %w[朝の配置決めに時間がかかる 休憩の順番を考えるのが大変 スタッフへの説明に追われる 配置の判断が自分にしかできない].each do |title|
      assert_select ".lp-pain h3", text: title
    end
    assert_select ".lp-pain-close", text: "その毎日の段取り、ローテポンに任せてみませんか？"
  end

  test "できることの2番目と3番目は、何が楽になるかを見出しにし、見本を添える" do
    get root_url
    assert_select "section#features .lp-feature h3", text: /偏りの少ない休憩の時間割を、自動で作る/
    assert_select "section#features .lp-feature h3", text: "スタッフへの連絡・説明の手間を減らす。"
    assert_select "section#features .lp-mock .lp-sheet-grid"
    assert_select "section#features .lp-forecast li", count: 3
    assert_select "section#features .lp-share .lp-phone"
    # 言い切れないことは書かない
    %w[最適 公平な 必ず 防ぎます].each do |word|
      assert_not_includes response.body, word
    end
  end

  test "作った人の欄は、現場の判断を仕組みにしたことを伝え、交代制や施設の名前は出さない" do
    get root_url
    assert_select ".lp-maker h2", text: "現場を知っているからこそ、作れたサービス。"
    assert_select ".lp-maker-years b", text: "20"
    assert_select ".lp-maker-list li", count: 4
    assert_select ".lp-maker-list li", text: "一緒に配置できないスタッフの組み合わせも考えたい"
    assert_select ".lp-maker-message strong", text: "現場の責任者が大切にしてきた判断を、誰でも使える仕組みに。それがローテポンです。"
    maker = css_select(".lp-maker").text
    assert_not_includes maker, "交代制"
    assert_not_includes maker, "警備"
    assert_not_includes maker, "動物園"
  end

  test "悩みの次に、導入前と導入後を2列で4行並べ、測っていない数字は出さない" do
    get root_url
    assert_select ".lp-compare-section h2", text: "毎日の段取りは、こう変わります。"
    assert_select ".lp-compare .lp-compare-row", count: 4
    assert_select ".lp-compare-row .lp-compare-before", count: 4
    assert_select ".lp-compare-row .lp-compare-after", count: 4
    [
      [ "毎朝、スタッフの能力を確認する", "登録した評価をもとに、自動で配置" ],
      [ "誰をどこに配置するか、一人ずつ配置を考える", "条件に沿って、配置を自動で決める" ],
      [ "休憩の時間を手作業で調整する", "休憩の偏りを事前にチェック" ],
      [ "スタッフから「次はどこ？」と何度も聞かれる", "スタッフはリンクから各自で確認" ]
    ].each_with_index do |(before, after), i|
      assert_select ".lp-compare-row:nth-child(#{i + 1}) .lp-compare-before p", text: before
      assert_select ".lp-compare-row:nth-child(#{i + 1}) .lp-compare-main", text: after
    end
    # 悩みの欄のすぐ後、できることの前に置く
    body = response.body
    assert body.index("こんな悩み、毎日のようにありませんか？") < body.index("lp-compare-section")
    assert body.index("lp-compare-section") < body.index('id="features"')
    # 時間が何分・何割減るといった数字は載せない
    compare = css_select(".lp-compare-section").text
    assert_no_match(/\d+\s*(分|時間|%|％|割)/, compare)
  end

  test "法人プランの欄の下に、導入するときに確かめたいことを、実装と規約に合う言い方で出す" do
    get root_url
    assert_select ".lp-plan-corp a[href='#corporate']"
    assert_select "section#price .lp-corp#corporate h3", text: "法人プランで導入するときのこと"
    %w[契約の単位 人数と現場の数 辞めた人のアカウント スタッフの評価 データの保存 アカウントとデータの削除 申し込みと支払い お問い合わせ].each do |title|
      assert_select ".lp-corp-list dt", text: title
    end
    corp = css_select(".lp-corp").text
    assert_includes corp, "1事業所（支社・営業所）ごとの契約です。その事業所の複数の現場を、1つの契約でまとめて管理できます。"
    assert_includes corp, "ほかの事業所でも使うときは、事業所ごとに契約が必要です。"
    assert_includes corp, "現場の数・1日の出勤人数・ログインできる人数に上限はありません。"
    assert_includes corp, "会社の管理者が「会社の設定」の画面から削除できます。"
    assert_includes corp, "スタッフに渡す共有のページには出ません。"
    assert_includes corp, "国内のデータセンターにあるサーバーに保存します。"
    assert_includes corp, "ローテポンのサーバーには保存しません。"
    assert_includes corp, "運営者にご連絡いただければ、アカウントとデータを削除します"
    assert_includes corp, "2営業日以内に運営者からご連絡します。"
    assert_includes corp, "クレジットカードか請求書を選べます。"
    assert_includes corp, "メールで受け付けています"
    assert_select ".lp-corp a[href='#{terms_path}']", text: "利用規約"
    assert_select ".lp-corp a[href='#{apply_path(type: "corporate")}']", text: "法人プランの申し込み"
    # 主ボタン(オレンジ)は使わない
    assert_select ".lp-corp .lp-btn-primary", count: 0
    # できないことは書かない(電話の窓口・専任の担当・稼働率の約束はない)
    %w[電話サポート 専任 24時間 99.9].each do |word|
      assert_not_includes corp, word
    end
  end

  test "料金の表の下に、お試しは無料・カード不要と、そのまま無料プランで使い続けられることを出す" do
    get root_url
    assert_select ".lp-plan-main .lp-plan-catch", text: "毎日の配置決めと休憩回しを、わずかな費用で効率化。"
    assert_select ".lp-plan-corp .lp-plan-catch", text: "現場数・出勤人数・ログイン人数の上限なし。事業所単位で導入できます。"
    assert_select ".lp-trial-box strong", text: "まずは2週間無料。使ってみてのアンケートに答えると、さらに2週間（合計4週間）。"
    assert_select ".lp-trial-box p", text: /クレジットカードの登録も不要です。お試しのあとは、法人・個人・無料から選べます。/
    assert_select ".lp-trial-box p", text: /選ばなければ、そのまま無料プラン（1日の出勤#{Organization::FREE_ATTENDANCE_LIMIT}人まで）で使い続けられます。/
    # お試し中は法人の機能も使え、お試しのあとは使えなくなる(データは残る)と書く
    assert_select ".lp-note", text: /お試し中は法人プランと同じく.*CSV の書き出しとトラブル報告も使えます。お試しが終わると、法人の機能は法人プランにするまで使えません（データは残ります）。/
    assert_select ".lp-faq dt", text: "お試し中に足した現場やログインできる人は、お試しのあとどうなりますか？"
    assert_select ".lp-switch"
  end

  test "法人プランのカードとよくある質問に、CSV の書き出しを、給与計算・勤怠管理の代わりと言わずに出す" do
    get root_url
    assert_select ".lp-plan-corp li", text: "時間割の記録と出勤の一覧を、CSV（Excel で開ける形）で書き出せる"
    # 個人・無料のカードには出さない
    assert_select ".lp-plan:not(.lp-plan-corp) li", text: /CSV/, count: 0
    assert_select ".lp-faq dt", text: "出勤の記録を、日報や給与の計算に使えますか？"
    assert_select ".lp-faq dd", text: /\A法人プランでは、期間を選んで、時間割の記録（日付・時間・配置場所・担当者）と出勤の一覧/
    assert_select ".lp-faq dd", text: /勤怠管理や給与計算そのものの機能はありません。お試し中も書き出せますが、お試しのあとの個人プラン・無料プランでは書き出せません。/
    %w[連携 自動で給与].each do |word|
      assert_not_includes response.body, word
    end
  end

  test "できることの後に、ルールは下へ・報告は上へ、の3段の流れで現場の情報をつなぐ機能を出す" do
    get root_url
    assert_select "section#relay h2", text: "決まりごとは下へ。気づいたことは上へ。"
    # 上から 会社の管理者 → 現場の責任者 → スタッフ の3段
    assert_select "#relay .lp-relay-tier-name", count: 3
    %w[会社の管理者 現場の責任者 スタッフ].each_with_index do |name, i|
      assert_equal name, css_select("#relay .lp-relay-tier-name")[i].text
    end
    # 向きは矢印の色や形だけに頼らず、文字でも書く
    assert_select "#relay .lp-relay-step.is-down .lp-relay-dir", text: "責任者からスタッフへ"
    assert_select "#relay .lp-relay-step.is-up .lp-relay-dir", text: "スタッフから責任者へ"
    assert_select "#relay .lp-relay-step h3", text: "現場のルールを、いつでも読める場所に。"
    assert_select "#relay .lp-relay-step h3", text: "些細なことも逃さずキャッチ"
    assert_select "#relay .lp-relay-step h3", text: "現場で起きたことを、会社とリアルタイムで共有"
    relay = css_select("#relay").text
    # 機能と得だけを短く書く(細かい仕様はよくある質問へ)。「通知」とは書かない(メールなどの知らせは無い)
    assert_includes relay, "会社の管理者の画面にもリアルタイムで表示。取引先へのフォローも迅速に。"
    assert_includes relay, "「言った・言わない」のスタッフ間の無用なトラブルを減らせます。"
    assert_includes relay, "現場に長くいて、そう感じてきました。"
    assert_includes relay, "名前を書かずに報告できる"
    assert_not_includes relay, "通知"
    assert_select "#relay .lp-relay-sub", count: 0
    # 置き場所: できることの後、作った人の前
    body = response.body
    assert body.index('id="features"') < body.index('id="relay"')
    assert body.index('id="relay"') < body.index("lp-maker-section")
    # 主ボタン(オレンジ)は使わない
    assert_select "#relay .lp-btn-primary", count: 0
  end

  test "トラブル報告は法人プランだけと明記し、ルールとスタッフの報告はどのプランでも使えると書く" do
    get root_url
    # トラブル報告の欄の札と本文
    assert_select "#relay .lp-relay-step-wide .lp-relay-tag.is-corp", text: "法人プランだけ"
    assert_select "#relay .lp-relay-step-wide .lp-relay-tag.is-corp", text: "法人プランだけ"
    assert_select "#relay .lp-relay-pair .lp-relay-tag", text: "個人・法人どちらも", count: 2
    # 料金: トラブル報告は法人のカードだけ。ルールと報告は無料・個人のカードにも
    assert_select ".lp-plan-corp li", text: "トラブル報告を、会社と現場の同じページで共有できる"
    assert_select ".lp-plan:not(.lp-plan-corp) li", text: /トラブル報告/, count: 0
    assert_select ".lp-plan:not(.lp-plan-corp):not(.lp-plan-main) li", text: "現場のルールと、スタッフからの報告（匿名可）"
    assert_select ".lp-plan-main li", text: "現場のルールと、スタッフからの報告（匿名可）"
    # よくある質問
    assert_select ".lp-faq dt", text: "スタッフからの報告は、誰が送ったか分かりますか？"
    assert_select ".lp-faq dt", text: "トラブル報告は、個人プランでも使えますか？"
    assert_select ".lp-faq dd", text: /\Aトラブル報告は、法人プランの機能です。お試し中は使えますが、お試しのあとの個人プランと無料プランでは使えません（書いた報告は残ります）。/
    assert_select ".lp-faq dd", text: /新しいトラブル報告はメールではお知らせしません。/
  end

  test "新しく足した機能の説明では、言い切りや、ない機能の言葉を使わない" do
    get root_url
    added = [ css_select("#relay").text, css_select(".lp-more").text, css_select(".lp-plans").text,
              css_select(".lp-faq-item").select { |item| item.text.include?("報告") }.map(&:text).join ].join
    %w[最適 必ず 公平 連携 チャット 勤怠管理 自動で届 すぐに届 通知されます].each do |word|
      assert_not_includes added, word
    end
    # できることの「ほかにも」に足した3つは、言い切らない言い方
    assert_select ".lp-more li", text: "「配置場所は固定」の班も作れます。持ち場の人は動かず、休憩回しの人が順に入って休憩を回します"
    assert_select ".lp-more li", text: "自動配置では、班ごとの休憩の偏りが小さくなるように組みます"
    assert_select ".lp-more li", text: "自動配置で人数などが足りないときは、どこが足りないかを画面で知らせます"
  end

  test "最後の呼びかけで、もう一度お試しに誘う" do
    get root_url
    assert_select ".lp-final h2", text: "毎朝の配置決めに、悩む時間を減らしませんか？"
    assert_select ".lp-final .lp-final-trial strong", text: "まずは2週間、無料で体験。アンケートに答えると、さらに2週間。"
    assert_select ".lp-final .lp-cta a[href='#{signup_path}']"
  end
end
