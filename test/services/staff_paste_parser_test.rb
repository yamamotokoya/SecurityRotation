require "test_helper"

class StaffPasteParserTest < ActiveSupport::TestCase
  def rows(text) = StaffPasteParser.new(text).rows

  def row(name, employee_number: "", branch_name: "", name_kana: "")
    { "employee_number" => employee_number, "name" => name, "branch_name" => branch_name, "name_kana" => name_kana }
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
    parser = StaffPasteParser.new("あ" * 20_000)
    assert parser.too_long?
    assert parser.empty?
  end
end
