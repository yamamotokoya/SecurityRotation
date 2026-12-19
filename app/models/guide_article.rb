# 現場の手引き(/guide)の記事。データベースには持たず、ここの一覧(ALL)と記事の本文のファイルで持つ。
#
# 記事を足すとき:
# 1. 下の ALL に1行足す(slug・題名・説明・公開日・更新日)。並びは新しい記事を上に
# 2. 本文を app/views/guides/articles/_<slug の - を _ にしたもの>.html.erb に書く
#    (例: break-rotation → _break_rotation.html.erb)。見出しは h2 から
# 3. 中身を大きく直したら updated_on を直す(sitemap.xml の lastmod と、記事の「更新」の日付に出る)
#
# - slug は英小文字・数字・ハイフンだけ(アドレス /guide/<slug> になる。あとから変えない。
#   消したり変えたりすると、それまでの見た人の数も /numbers の表から消える)
# - title は検索結果に出る題名。description は検索結果の説明文(120字前後)
# - 見た人の数は記事ごとに DailyPageVisit の page「guide/<slug>」で数える(一覧は「guide」)
GuideArticle = Data.define(:slug, :title, :description, :published_on, :updated_on) do
  def to_param = slug
  def path = "/guide/#{slug}"
  def partial = "guides/articles/#{slug.tr('-', '_')}"
  # 数える画面の名前(DailyPageVisit の page)
  def visit_page = "guide/#{slug}"
end

class GuideArticle
  INDEX_VISIT_PAGE = "guide"

  ALL = [
    new(
      slug: "labor-law-break",
      title: "警備の休憩は何分必要？労働基準法の休憩（45分・60分）と、お客さんが多い日でも休憩を取らせる配置",
      description: "労働時間が6時間を超えたら45分、8時間を超えたら60分。労働基準法第34条の休憩の決まり（途中に・一斉に・自由に）と、" \
                   "手待ち時間の扱い、警備の現場で交代で休憩を取らせるときの確かめどころ、お客さんが多い日に兼任で休憩を取らせる工夫を、" \
                   "現場のリーダー20年の経験からまとめました。",
      published_on: Date.new(2026, 12, 17),
      updated_on: Date.new(2026, 12, 17)
    ),
    new(
      slug: "psychological-safety",
      title: "なんでも言える現場は甘い？心理的安全性と現場の実感から考える、物を言いやすい現場の作り方",
      description: "分からないことを聞けずにミスになる。おかしいと思っても言わない。心理的安全性の考え方をもとに、" \
                   "新しい人への聞き方、ミスの報告への接し方、きつく当たるベテランへの伝え方、言いやすさと甘さのちがいを、" \
                   "現場のリーダー20年の経験からまとめました。",
      published_on: Date.new(2026, 12, 10),
      updated_on: Date.new(2026, 12, 10)
    ),
    new(
      slug: "near-miss-heinrich",
      title: "ヒヤリハットはなぜ報告されない？ハインリッヒの法則と現場の実感から考える、事故の芽の共有",
      description: "1件の重い事故の陰に、300件のヒヤリハット。ハインリッヒの法則をもとに、くり返すヒヤリ、別の場所で起きていたヒヤリ、" \
                   "報告が上がらない理由、朝礼とホワイトボードでの共有、初めての人には現地で見せることを、" \
                   "現場のリーダー20年の経験からまとめました。",
      published_on: Date.new(2026, 12, 9),
      updated_on: Date.new(2026, 12, 9)
    ),
    new(
      slug: "staff-stage-leadership",
      title: "新人とベテラン、同じ教え方でいい？状況対応型リーダーシップと現場の実感から考える、任せ方の段階",
      description: "初めての人には細かく、ベテランには任せる。相手の段階で関わり方を変える状況対応型リーダーシップをもとに、" \
                   "言いすぎ・言わなさすぎの困りごと、任せる目安、慣れたころの油断、ベテランと応援の人への接し方を、" \
                   "現場のリーダー20年の経験からまとめました。",
      published_on: Date.new(2026, 12, 9),
      updated_on: Date.new(2026, 12, 9)
    ),
    new(
      slug: "break-comparison",
      title: "「あの人だけ休憩が多い」はなぜ起きる？公平理論と現場の実感から考える、休憩・配置場所の偏りへの不満",
      description: "小さな偏りでも、スタッフは「自分ばかり」と感じます。人は自分とほかの人の釣り合いを比べるという公平理論をもとに、" \
                   "比べられるもの、不満が広がるしくみ、説明だけでは納得されない理由と埋め合わせ、役割を任せる工夫を、" \
                   "現場のリーダー20年の経験からまとめました。",
      published_on: Date.new(2026, 12, 8),
      updated_on: Date.new(2026, 12, 8)
    ),
    new(
      slug: "vigilance-rotation",
      title: "集中は何分もつ？研究と現場の実感から考える、交代（ローテーション）の間隔の決め方",
      description: "同じ配置場所に長く立つと、頭がぼーっとしてくる。研究では見張りの集中は30分ほどで落ち始めます。" \
                   "現場の実感とのちがい、退屈な配置場所ほど集中が切れやすい理由、交代の間隔の決め方と申し送りの注意を、" \
                   "現場のリーダー20年の経験からまとめました。",
      published_on: Date.new(2026, 12, 8),
      updated_on: Date.new(2026, 12, 8)
    ),
    new(
      slug: "queue-management",
      title: "行列の整理のコツ（途中合流・割り込みへの対応と、混む日の配置）",
      description: "長い行列でいちばん多いトラブルは、あとから家族や友人が列に入る途中合流です。" \
                   "見つけたときの声のかけ方、列のまん中の受付で合流できなくする仕組みと運用、混む日の配置と休憩回しを、" \
                   "現場のリーダー20年の経験からまとめました。",
      published_on: Date.new(2026, 12, 8),
      updated_on: Date.new(2026, 12, 8)
    ),
    new(
      slug: "regular-customer-distance",
      title: "常連客とスタッフの距離感（「あの人にだけ親切」と言われないために、現場のリーダーが決めておくこと）",
      description: "毎日顔を合わせる常連さんと特定のスタッフが親しくなると、ほかのお客さんから「あの人にだけ親切」と見られ、苦情になることがあります。" \
                   "「距離感に気をつけて」が伝わらない理由、行動で伝える目安、配置場所を固定しすぎない配置の工夫を、" \
                   "現場のリーダー20年の経験からまとめました。",
      published_on: Date.new(2026, 12, 6),
      updated_on: Date.new(2026, 12, 6)
    ),
    new(
      slug: "customer-filming-staff",
      title: "お客さんにスタッフがスマホを向けられたら（撮影されたときの対応と、確かめるときの線引き）",
      description: "対応が気に入らなかったお客さんが、スタッフにスマホを向ける。最近の現場ではめずらしくありません。" \
                   "撮りましたかと確かめるときの線引き、スマホを取り上げる権限はないこと、撮られたスタッフへの気配りと配置の替え方を、" \
                   "現場のリーダー20年の実際の対応からまとめました。",
      published_on: Date.new(2026, 12, 6),
      updated_on: Date.new(2026, 12, 6)
    ),
    new(
      slug: "customer-harassment-law",
      title: "カスハラとは？当てはまる行為の例と、2026年10月の義務化で警備・イベントの現場がやること",
      description: "どこからがカスハラか。厚生労働省の指針の例を、ぶつかる・脅す・無断で撮る・居座るなど警備やイベントの場面に置き換え、" \
                   "正当な苦情との違いとあわせて整理しました。2026年10月に義務になった会社の対策、警備員を守るのは誰か、" \
                   "現場のリーダーが決めておくことも、現場のリーダー20年の経験からまとめています。",
      published_on: Date.new(2026, 12, 6),
      updated_on: Date.new(2026, 12, 6)
    ),
    new(
      slug: "guard-trouble-law",
      title: "警備員にできること・できないこと（「暴行だ」と言われたときの線引きと、威力業務妨害・不退去罪）",
      description: "出口から入ろうとする人を止めたら「暴行だ」と言われた。警備員には警察のような権限はありません。" \
                   "体を使ってよい範囲の目安と、暴行・威力業務妨害・不退去罪・現行犯の逮捕を現場の言葉で説明し、" \
                   "人を増やせない現場でトラブルに強い配置の決め方を、現場のリーダー20年の経験からまとめました。",
      published_on: Date.new(2026, 12, 6),
      updated_on: Date.new(2026, 12, 6)
    ),
    new(
      slug: "new-staff-briefing",
      title: "初めて来た警備員への業務の教え方（口頭と紙の弱点と、当日の動きの伝え方）",
      description: "初めての警備員に業務が伝わらないと、持ち場に迷う・交代の時間を間違えるなどで、ほかのスタッフの休憩が減ります。" \
                   "口頭と紙の弱点、伝える順番、お客さん側から業務の意味を伝える理由、あとで聞きに行くフォローまで、" \
                   "現場のリーダー20年の経験と、ローテポンでの伝え方をまとめました。",
      published_on: Date.new(2026, 11, 20),
      updated_on: Date.new(2026, 11, 20)
    ),
    new(
      slug: "break-balance",
      title: "警備の休憩回しで、休憩の偏りを減らす考え方（例外での調整と、違う日の埋め合わせ）",
      description: "休憩回しでは、少しの偏りでも毎日積み重なると、スタッフの不満になります。" \
                   "偏りを特定の人に背負わせず順番に回す考え方、例外の配置での調整、違う日の埋め合わせまで、" \
                   "現場のリーダー20年の経験と、ローテポンでのそろえ方をまとめました。",
      published_on: Date.new(2026, 11, 20),
      updated_on: Date.new(2026, 11, 20)
    ),
    new(
      slug: "placement-chart",
      title: "警備の配置表の作り方（使い回せる形と、エクセルのひな形）",
      description: "配置表を一から作ると、配置が多い日は1時間近くかかることもあります。" \
                   "横の列を名前ではなく A・B・C の記号にして毎朝出勤者を割り振る、使い回せる配置表の作り方と、" \
                   "急な欠勤で初めての人が入るときの直し方を、無料のエクセルのひな形つきでまとめました。",
      published_on: Date.new(2026, 11, 17),
      updated_on: Date.new(2026, 11, 17)
    ),
    new(
      slug: "support-staff-placement",
      title: "応援の警備員が多い日の配置の決め方（初めての人の配置場所と、当日の動きの伝え方）",
      description: "応援の警備員が多い日は、朝の点呼で初めて会う人を、力量が分からないまま配置場所に振り分けることになります。" \
                   "初めての人をどこに配置するか、近くに誰を配置するか、当日の動きの伝え方、名前で呼ぶ理由まで、現場のリーダー20年の経験からまとめました。",
      published_on: Date.new(2026, 11, 17),
      updated_on: Date.new(2026, 11, 17)
    ),
    new(
      slug: "break-rotation",
      title: "警備の休憩回しの組み方（1コマの長さの決め方と、人数別の例）",
      description: "休憩回しとは何かから、1コマの長さの決め方、人数別の休憩の間隔の表、夏場の注意までをまとめました。" \
                   "紙・エクセル・アプリのどれで休憩回しの表を作るかの違いと、「誰をどこに配置するか」も、現場の責任者向けに書いています。",
      published_on: Date.new(2026, 11, 15),
      updated_on: Date.new(2026, 11, 29)
    )
  ].freeze

  def self.all = ALL
  def self.find_by_slug(slug) = ALL.find { |article| article.slug == slug.to_s }
  # 一覧のページの更新日(いちばん新しい記事の更新日)
  def self.last_updated_on = ALL.map(&:updated_on).max
  # 数える画面の名前(一覧と各記事)
  def self.visit_pages = [ INDEX_VISIT_PAGE, *ALL.map(&:visit_page) ]
end
