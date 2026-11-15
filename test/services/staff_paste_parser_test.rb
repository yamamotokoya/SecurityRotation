require "test_helper"

class StaffPasteParserTest < ActiveSupport::TestCase
  def rows(text) = StaffPasteParser.new(text).rows

  def row(name, employee_number: "", branch_name: "", name_kana: "", staff_type: "")
    { "employee_number" => employee_number, "name" => name, "branch_name" => branch_name, "name_kana" => name_kana,
      "staff_type" => staff_type }
  end

  test "1列だけなら名前として読み、空行・前後の空白は除き、全角スペースは半角にそろえる" do
    text = "  山田　太郎 \r\n\r\n佐藤 花子\n\t\n"
    assert_equal [ row("山田 太郎"), row("佐藤 花子") ], rows(text)
  end

  test "見出しが無いタブ区切りは、数字の列を社員番号、残りを名前・所属先とみなす" do
    text = "1001\t鈴木 一郎\t東京支社\n１００２\t田中 次郎\t大阪支社\n"
    assert_equal [ row("鈴木 一郎", employee_number: "1001", branch_name: "東京支社"),
                   row("田中 次郎", employee_number: "1002", branch_name: "大阪支社") ], rows(text)
  end

  test "社員番号の列が名前の後ろにあっても見分ける。英数字・ハイフンの番号も社員番号とみなす" do
    text = "鈴木 一郎\tA-101\n田中 次郎\tA-102\n"
    assert_equal [ row("鈴木 一郎", employee_number: "A-101"), row("田中 次郎", employee_number: "A-102") ], rows(text)
  end

  test "数字の列が無ければ、1列目を名前、2列目を所属先とみなす" do
    assert_equal [ row("鈴木 一郎", branch_name: "東京支社") ], rows("鈴木 一郎\t東京支社")
  end

  test "1行目が見出しなら、その並びで読む(ふりがなも読む)" do
    text = "所属先\t氏名\tフリガナ\t社員番号\n東京支社\t鈴木 一郎\tスズキ イチロウ\t1001\n"
    assert_equal [ row("鈴木 一郎", employee_number: "1001", branch_name: "東京支社", name_kana: "すずき いちろう") ], rows(text)
  end

  test "見出しが「名前」1列だけでも見出しとして読み飛ばす" do
    assert_equal [ row("山田 太郎") ], rows("名前\n山田 太郎")
  end

  test "タブが無い行はカンマ区切りとして読む" do
    text = "社員番号,氏名,所属先\n1001,鈴木 一郎,東京支社\n"
    assert_equal [ row("鈴木 一郎", employee_number: "1001", branch_name: "東京支社") ], rows(text)
  end

  test "ひらがな・カタカナでないふりがなは捨てる" do
    assert_equal [ row("鈴木", name_kana: "") ], rows("氏名\tふりがな\n鈴木\tsuzuki")
  end

  test "空の貼り付けは行が無い" do
    assert StaffPasteParser.new("  \n\t\n").empty?
    assert StaffPasteParser.new(nil).empty?
  end

  test "上限より多い行は読まずに知らせる" do
    text = (1..(StaffPasteParser::MAX_ROWS + 1)).map { |i| "人#{i}" }.join("\n")
    parser = StaffPasteParser.new(text)
    assert parser.too_many?
    assert parser.empty?
    assert_not StaffPasteParser.new("氏名\n" + text.lines.first(StaffPasteParser::MAX_ROWS).join).too_many?
  end

  test "1から1ずつ増える列(連番)は社員番号とみなさず、名前にもしない" do
    text = "1\t鈴木 一郎\t東京支社\n2\t田中 次郎\t大阪支社\n3\t佐藤 三郎\t東京支社\n"
    assert_equal [ row("鈴木 一郎", branch_name: "東京支社"), row("田中 次郎", branch_name: "大阪支社"),
                   row("佐藤 三郎", branch_name: "東京支社") ], rows(text)
  end

  test "2桁以下の数字だけの列(年齢など)は社員番号とみなさない。社員番号の列はそのまま見分ける" do
    text = "1001\t鈴木 一郎\t35\n1002\t田中 次郎\t42\n"
    assert_equal [ row("鈴木 一郎", employee_number: "1001"), row("田中 次郎", employee_number: "1002") ], rows(text)
    assert_equal [ row("鈴木 一郎") ], rows("鈴木 一郎\t35")
  end

  test "連番と社員番号の両方があれば、連番でない方を社員番号とみなす" do
    text = "1\t5001\t鈴木 一郎\n2\t5003\t田中 次郎\n"
    assert_equal [ row("鈴木 一郎", employee_number: "5001"), row("田中 次郎", employee_number: "5003") ], rows(text)
  end

  test "「番号」だけの見出しは社員番号の見出しとみなさない" do
    assert_not_includes StaffPasteParser::HEADERS["employee_number"], "番号"
    assert_equal [ row("鈴木 一郎", employee_number: "1001") ], rows("社員コード\t氏名\n1001\t鈴木 一郎")
  end

  test "長すぎる貼り付けは読まずに知らせる" do
    parser = StaffPasteParser.new("あ" * 70_000)
    assert parser.too_long?
    assert parser.empty?
  end

  # ===== 会社ごとに形の違う名簿 =====

  test "見出しが無くても、短い姓と名の列が並んでいれば、空白1つでつないで氏名にする" do
    parser = StaffPasteParser.new("山田\t太郎\tA警備\n佐藤\t花子\tB警備\n")
    assert_equal %w[last_name first_name branch_name], parser.columns
    assert_equal [ row("山田 太郎", branch_name: "A警備"), row("佐藤 花子", branch_name: "B警備") ], parser.rows
  end

  test "見出しの言い方が違っても見出しとして読む(従業員番号・スタッフ名・派遣元)" do
    parser = StaffPasteParser.new("従業員番号\tスタッフ名\t派遣元\n1001\t鈴木 一郎\tA警備\n")
    assert parser.header?
    assert_equal [ row("鈴木 一郎", employee_number: "1001", branch_name: "A警備") ], parser.rows
  end

  test "電話番号の列は社員番号にしない(使わない)" do
    parser = StaffPasteParser.new("鈴木 一郎\t090-1234-5678\tA警備\n田中 次郎\t08011112222\tB警備\n")
    assert_equal %w[name skip branch_name], parser.columns
    assert_equal [ row("鈴木 一郎", branch_name: "A警備"), row("田中 次郎", branch_name: "B警備") ], parser.rows
  end

  test "電話番号の列があっても、社員番号の列は見分ける" do
    parser = StaffPasteParser.new("1001\t鈴木 一郎\t03-1234-5678\n1002\t田中 次郎\t03-2222-3333\n")
    assert_equal %w[employee_number name skip], parser.columns
  end

  test "見出しが「姓」「名」なら、つないで氏名にする" do
    parser = StaffPasteParser.new("社員番号\t姓\t名\n1001\t鈴木\t一郎\n1002\t田中\t\n")
    assert_equal [ row("鈴木 一郎", employee_number: "1001"), row("田中", employee_number: "1002") ], parser.rows
    assert_empty parser.warnings
  end

  test "見出しは空白・全角半角・大文字小文字をそろえて比べる" do
    { "ｽﾀｯﾌ ID" => "employee_number", "社員ｎｏ" => "employee_number", "氏名（漢字）" => "name", "苗字" => "last_name",
      "ﾌﾘｶﾞﾅ" => "name_kana", "所属 会社" => "branch_name", "営業所" => "branch_name" }.each do |heading, role|
      assert_equal role, StaffPasteParser::HEADER_ROLES[StaffPasteParser.header_key(heading)], heading
    end
    %w[番号 No NO. 名前(下の名前)].each do |heading|
      assert_not_equal "employee_number", StaffPasteParser::HEADER_ROLES[StaffPasteParser.header_key(heading)], heading
    end
  end

  test "割り当てを指定すると、そのとおりに読む。見出しの有無も指定できる" do
    text = "ID\t姓\t名\t電話\n5001\t山田\t太郎\t090-1111-2222\n"
    parser = StaffPasteParser.new(text, columns: %w[employee_number last_name first_name skip], header: true)
    assert_equal [ row("山田 太郎", employee_number: "5001") ], parser.rows

    parser = StaffPasteParser.new("山田\t太郎\n", columns: %w[name branch_name], header: false)
    assert_equal [ row("山田", branch_name: "太郎") ], parser.rows
    assert_not parser.header?
  end

  test "知らない役は「使わない」として読む。列の数より多い指定は捨てる" do
    parser = StaffPasteParser.new("山田 太郎\tA警備\n", columns: %w[name hacked extra], header: false)
    assert_equal %w[name skip], parser.columns
  end

  test "同じ役が2つの列にあれば知らせて左の列で読む。名前の列が無ければ知らせる" do
    parser = StaffPasteParser.new("1001\t2002\t山田 太郎\n", columns: %w[employee_number employee_number name], header: false)
    assert_equal [ row("山田 太郎", employee_number: "1001") ], parser.rows
    assert_match "「社員番号」が2つの列で選ばれています", parser.warnings.join

    parser = StaffPasteParser.new("1001\t山田 太郎\n", columns: %w[employee_number skip], header: false)
    assert_match "名前の列を選んでください", parser.warnings.join
    assert_equal [ row("", employee_number: "1001") ], parser.rows
  end

  test "列ごとの見本は、見出しを除いた最初の3行" do
    parser = StaffPasteParser.new("氏名\n一\n二\n三\n四\n")
    assert_equal [ { index: 0, heading: "氏名", samples: %w[一 二 三], role: "name" } ], parser.column_samples
  end

  test "見出しが無いとき、カナだけの列はふりがなとみなす" do
    parser = StaffPasteParser.new("鈴木 一郎\tスズキ イチロウ\t東京支社\n")
    assert_equal [ row("鈴木 一郎", branch_name: "東京支社", name_kana: "すずき いちろう") ], parser.rows
  end

  test "見出しで社員番号とみなした列でも、連番・2桁以下・電話番号なら使わないにして知らせる" do
    parser = StaffPasteParser.new("ID\t氏名\n1\t鈴木 一郎\n2\t田中 次郎\n")
    assert_equal %w[skip name], parser.columns
    assert_equal [ row("鈴木 一郎"), row("田中 次郎") ], parser.rows
    assert_match "1列目は連番のようなので社員番号にしていません", parser.warnings.join

    parser = StaffPasteParser.new("氏名\tコード\n鈴木 一郎\t090-1234-5678\n")
    assert_equal %w[name skip], parser.columns
    assert_match "2列目は電話番号のようなので社員番号にしていません", parser.warnings.join

    assert_empty StaffPasteParser.new("ID\t氏名\n1001\t鈴木 一郎\n").warnings
  end

  test "割り当てで社員番号を選び直せば、連番の列でも社員番号として読む" do
    parser = StaffPasteParser.new("ID\t氏名\n1\t鈴木 一郎\n", columns: %w[employee_number name], header: true)
    assert_equal [ row("鈴木 一郎", employee_number: "1") ], parser.rows
    assert_empty parser.warnings
  end

  test "姓・名と推測するのは、漢字1〜3文字の2列で、2列目にくり返しが無く、右にもう1列あるときだけ" do
    assert_equal %w[name branch_name], StaffPasteParser.new("山田\t東京\n佐藤\t大阪\n林\t本部\n").columns
    # 2列目がくり返す(所属先らしい)
    assert_equal %w[name branch_name skip], StaffPasteParser.new("山田\t本社\tA班\n佐藤\t本社\tB班\n").columns
    # 2列目がカナ
    assert_equal %w[name name_kana branch_name], StaffPasteParser.new("山田\tヤマダ\tA警備\n").columns
    # 見出しがあるときは推測しない(見出しの言葉が無ければ使わない)
    parser = StaffPasteParser.new("社員番号\t苗\t字\tx\n1001\t山田\t太郎\tA警備\n")
    assert_not_includes parser.columns, "last_name"
  end

  # ===== 区分・ふりがなの2列 =====

  test "区分の列は、名簿の言い方をそのまま使う(全角スペースは半角にそろえる)" do
    text = "氏名\t雇用形態\n一\t正社員\n二\t派遣　A\n三\t\n"
    parser = StaffPasteParser.new(text)
    assert parser.staff_type_column?
    assert_equal [ row("一", staff_type: "正社員"), row("二", staff_type: "派遣 A"), row("三") ], parser.rows
    %w[区分 社員区分 種別 雇用区分].each { |word| assert_equal "staff_type", StaffPasteParser::HEADER_ROLES[StaffPasteParser.header_key(word)] }
  end

  test "見出しが無くても、どの値も社員・アルバイト・派遣などの列は区分とみなす" do
    parser = StaffPasteParser.new("鈴木 一郎\t社員\t東京支社\n田中 次郎\t派遣\t大阪支社\n")
    assert_equal %w[name staff_type branch_name], parser.columns
    assert_not StaffPasteParser.new("鈴木 一郎\t東京支社\n").staff_type_column?
  end

  test "「従業員ID」は社員番号の見出し" do
    assert_equal "employee_number", StaffPasteParser::HEADER_ROLES[StaffPasteParser.header_key("従業員ID")]
    assert_equal [ row("浜田 一樹", employee_number: "S-301") ], StaffPasteParser.new("従業員ID\tスタッフ名\nS-301\t浜田 一樹").rows
  end

  test "ふりがなが「セイ」「メイ」の2列なら、空白1つでつなぐ" do
    text = "No,姓,名,セイ,メイ,派遣会社,電話番号\n1,木村,拓也,キムラ,タクヤ,Aセキュリティ,090-1111-2201\n"
    parser = StaffPasteParser.new(text)
    assert_equal %w[skip last_name first_name kana_last kana_first branch_name skip], parser.columns
    assert_equal [ row("木村 拓也", branch_name: "Aセキュリティ", name_kana: "きむら たくや") ], parser.rows
    %w[姓カナ フリガナ(名) ふりがな（姓） せい].each { |word| assert_includes %w[kana_last kana_first], StaffPasteParser::HEADER_ROLES[StaffPasteParser.header_key(word)], word }
  end

  test "見出しが無くても、姓・名のあとのカナ2列はふりがな(姓)・ふりがな(名)とみなす" do
    parser = StaffPasteParser.new("木村\t拓也\tキムラ\tタクヤ\tA警備\n")
    assert_equal %w[last_name first_name kana_last kana_first branch_name], parser.columns
    assert_equal "きむら たくや", parser.rows.first["name_kana"]
  end

  test "見出しが2〜5行目にあれば、上の行は題名とみなして読まない" do
    parser = StaffPasteParser.new("11月 派遣スタッフ名簿\n作成: 総務\n社員番号\t氏名\n1001\t鈴木 一郎\n")
    assert_equal 2, parser.title_rows
    assert parser.header?
    assert_equal [ row("鈴木 一郎", employee_number: "1001") ], parser.rows
    # 見出しが見つからなければ今のまま
    parser = StaffPasteParser.new("名簿\n鈴木 一郎\n")
    assert_equal 0, parser.title_rows
    assert_equal 2, parser.rows.size
  end

  test "CSV から読んだ文字の上限は、貼り付けより緩い" do
    text = "氏名\n" + "あ" * 80_000
    assert StaffPasteParser.new(text).too_long?
    assert_not StaffPasteParser.new(text, csv: true).too_long?
  end

  test "2〜5行目で見出しとみなすのは、見出しの言葉が2つ以上ある行だけ" do
    parser = StaffPasteParser.new("山田 太郎\tA警備\n名\tB警備\n佐藤 花子\tC警備")
    assert_equal 0, parser.title_rows
    assert_includes parser.rows.map { |row| row["name"] }, "山田 太郎"
  end
end
