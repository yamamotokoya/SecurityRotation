# エクセルの名簿をコピーして貼り付けた文字を、スタッフ1人ずつの行に分ける。
# (AIは使わない。読んだ結果は確認画面で直してから登録する)
#
# - 区切りはタブ(エクセルからのコピー)。タブが無い行は、カンマ区切りも受ける。1列だけなら名前だけ。
# - 会社ごとに名簿の形が違うので、確認画面で「どの列が何か(列の割り当て)」と「1行目は見出しか」を選び直せる。
#   選んだ割り当て(columns:)・見出しの有無(header:)を渡すと、そのとおりに読む。渡さなければ推測する。
# - 列の役は ROLES のとおり。「姓」と「名」の列は、間に空白を1つ入れてつないで氏名にする(「氏名」の列があればそちらを使う)。
#   「ふりがな（姓）」「ふりがな（名）」も同じようにつなぐ。
#   「区分」は名簿の言い方(社員・アルバイト・派遣など)をそのまま使う(長さは確認画面で確かめる)。
#   同じ役を2つの列に選んだときは、左の列を使い、warnings で知らせる。
# - 推測:
#   - 1行目に見出しの言葉が無く2〜5行目にあれば、上の行は題名とみなして読まない。
#   - 1行目に見出しの言葉(HEADERS。「社員番号」「氏名」「姓」「名」「派遣元」など)があれば見出しとみなし、その並びで読む。
#     見出しで社員番号とみなした列でも、連番・2桁以下の数字・電話番号らしければ使わないにして知らせる。
#     見出しは空白・全角半角・大文字小文字をそろえて比べる。「番号」「No」だけの見出しは連番が多いので社員番号にしない。
#   - 見出しが無いとき: 1列なら名前。2列以上なら、数字(と英字・ハイフン)だけの列を社員番号、
#     残りの最初の列を名前、その次の列を所属先とみなす。1〜3文字の漢字の列が2つ並び(2列目に同じ値のくり返しが無い)、
#     その右にもう1列あれば姓と名とみなす(迷う形は名前＋所属先として読む)。
#     1,2,3… と1ずつ増える列(連番)、2桁以下の数字だけの列(年齢など)、電話番号らしい列は社員番号とみなさない。
#     数字だけの列・電話番号の列は名前・所属先にもしない。
# - 空行・前後の空白は除く。全角スペースは半角にそろえる。
# - MAX_ROWS 行より多いときは読まない(too_many? が true)。
class StaffPasteParser
  MAX_ROWS = 500
  MAX_BYTES = 200_000
  # CSV から読んだ文字の上限。Shift_JIS は UTF-8 に直すと膨らむので、ファイルの大きさ(MAX_BYTES)より緩める
  CSV_MAX_BYTES = 300_000
  # 名簿の上に題名の行があるとき、見出しの行を探す深さ(何行目まで)
  TITLE_SEARCH_ROWS = 5
  MAX_LENGTH = 50
  # 確認画面で割り当てを選べる列の数(これより右の列は使わない)
  MAX_COLUMNS = 20
  # 確認画面の「列の割り当て」に出す見本の行数
  SAMPLE_ROWS = 3

  # 列の役(確認画面の選択欄の並び)
  ROLES = {
    "name" => "氏名",
    "last_name" => "姓",
    "first_name" => "名",
    "employee_number" => "社員番号",
    "branch_name" => "所属先",
    "name_kana" => "ふりがな",
    "kana_last" => "ふりがな（姓）",
    "kana_first" => "ふりがな（名）",
    "staff_type" => "区分",
    "skip" => "使わない"
  }.freeze

  # 区分(Staff#staff_type)の長さ
  MAX_TYPE_LENGTH = 20
  # 見出しが無いとき、どの値もこの言い方なら区分の列とみなす(推測にだけ使う。値はそのまま使う)
  STAFF_TYPE_GUESS_WORDS = %w[社員 正社員 アルバイト バイト パート 派遣 契約社員 嘱託].freeze

  # 見出しの言い方(比べるときは header_key でそろえる)
  HEADERS = {
    "employee_number" => %w[社員番号 社員コード 社員no 社員No 社員NO 社員ID 従業員番号 従業員No 従業員ID 従業員コード
                            スタッフNo スタッフID スタッフ番号 スタッフコード ID コード employee_number],
    "name" => %w[氏名 名前 お名前 スタッフ名 従業員名 社員名 氏名(漢字) 名前(漢字) 漢字氏名 name],
    "last_name" => %w[姓 苗字 名字 氏],
    "first_name" => %w[名],
    "name_kana" => %w[ふりがな フリガナ よみがな ヨミガナ カナ かな フリガナ氏名 氏名カナ 氏名(カナ) 名前(カナ)
                      氏名ふりがな セイメイ name_kana],
    "kana_last" => %w[セイ せい 姓カナ 姓かな 姓フリガナ 姓ふりがな フリガナ(姓) ふりがな(姓) カナ(姓) フリガナ姓 ふりがな姓],
    "kana_first" => %w[メイ めい 名カナ 名かな 名フリガナ 名ふりがな フリガナ(名) ふりがな(名) カナ(名) フリガナ名 ふりがな名],
    "staff_type" => %w[区分 雇用区分 雇用形態 社員区分 種別],
    "branch_name" => %w[所属先 所属 支社名 支社 会社名 派遣元 派遣会社 所属会社 所属支社 所属支店 所属営業所 会社 支店 営業所 branch_name]
  }.freeze

  # 社員番号らしい値(数字を含み、英数字とハイフンだけ)
  EMPLOYEE_NUMBER_PATTERN = /\A(?=.*\d)[0-9A-Za-z\-]+\z/
  # 電話番号らしい値(0から始まりハイフン入り、または0から始まる10〜11桁)
  PHONE_PATTERN = /\A0\d{0,4}-\d{1,4}-\d{3,4}\z|\A0\d{9,10}\z/
  HYPHENS = "‐‑‒–—―−ー".freeze

  attr_reader :rows, :columns, :warnings, :title_rows

  # columns: 列ごとの役(ROLES のキー)の配列。header: 1行目が見出しなら true。どちらも nil なら推測する。
  # csv: true なら CSV から読んだ表(StaffCsvReader がタブ区切りに直したもの)。タブだけで分け、セルの中のカンマでは分けない
  def initialize(text, columns: nil, header: nil, csv: false)
    @text = text.to_s
    @csv = csv
    @rows = []
    @columns = []
    @warnings = []
    @table = []
    @title_rows = 0
    @too_many = false
    @too_long = @text.bytesize > (csv ? CSV_MAX_BYTES : MAX_BYTES)
    parse(columns, header) unless @too_long
  end

  def too_many? = @too_many
  def too_long? = @too_long
  def empty? = rows.empty?
  # 読める文字が1つも無い(空の貼り付け)
  def blank? = @table.empty?
  def header? = @header

  # 確認画面に出す、列ごとの見本: [{ index:, heading:, samples: [...], role: }]
  def column_samples
    data = @header ? @table.drop(1) : @table
    @columns.each_with_index.map do |role, index|
      { index: index, heading: (@table.first[index].to_s if @header),
        samples: data.first(SAMPLE_ROWS).map { |cells| cells[index].to_s }, role: role }
    end
  end

  # 見出しの言葉をそろえる(空白を除き、全角半角・大文字小文字をそろえる)
  def self.header_key(value) = value.to_s.unicode_normalize(:nfkc).gsub(/[[:space:]]/, "").downcase

  # 区分の列を選んであるか(無ければ、確認画面で「区分の列が無い人は」を入れてもらう)
  def staff_type_column? = @columns.include?("staff_type")

  HEADER_ROLES = HEADERS.flat_map { |role, words| words.map { |word| [ header_key(word), role ] } }.to_h.freeze

  private

  def parse(columns, header)
    @table = @text.sub("﻿", "").split(/\r\n|\r|\n/).map { |line| split_line(line) }.reject { |cells| cells.all?(&:blank?) }
    return if @table.empty?

    skip_title_rows
    width = [ @table.map(&:size).max, MAX_COLUMNS ].min
    header_roles = header_roles(@table.first)
    @header = header.nil? ? !header_roles.nil? : header
    @columns =
      if columns
        Array.new(width) { |index| ROLES.key?(columns[index].to_s) ? columns[index].to_s : "skip" }
      elsif @header && header_roles
        guard_number_column(Array.new(width) { |index| header_roles[index] || "skip" })
      else
        guess_columns(@header ? @table.drop(1) : @table, width, pair: !@header)
      end
    check_columns

    lines = @header ? @table.drop(1) : @table
    if lines.size > MAX_ROWS
      @too_many = true
      return
    end

    @rows = lines.filter_map { |cells| build_row(cells) }
  end

  def build_row(cells)
    value = ->(role) { (index = @columns.index(role)) ? cells[index].to_s : "" }
    name = normalize_text(value.("name"))
    name = normalize_text([ value.("last_name"), value.("first_name") ].compact_blank.join(" ")) if name.empty?
    kana = value.("name_kana")
    kana = [ value.("kana_last"), value.("kana_first") ].map { |part| normalize_text(part) }.compact_blank.join(" ") if kana.blank?
    row = {
      "employee_number" => normalize_number(value.("employee_number")),
      "name" => name,
      "branch_name" => normalize_text(value.("branch_name")),
      "name_kana" => normalize_kana(kana),
      "staff_type" => normalize_text(value.("staff_type"))
    }
    row if row["name"].present? || row["employee_number"].present?
  end

  # 見出しで社員番号とみなした列でも、連番・2桁以下の数字・電話番号らしければ使わない(推測のときだけ。選び直せば従う)
  def guard_number_column(roles)
    index = roles.index("employee_number")
    return roles unless index

    column = @table.drop(1).map { |cells| cells[index].to_s }.reject(&:blank?)
    reason =
      if column.empty? then nil
      elsif phone?(column) then "電話番号"
      elsif serial?(column) || small_numbers?(column) then "連番"
      end
    if reason
      roles[index] = "skip"
      @warnings << "#{index + 1}列目は#{reason}のようなので社員番号にしていません。社員番号なら選び直してください。"
    end
    roles
  end

  # 名簿の上に題名(「11月 派遣スタッフ名簿」など)の行があり、見出しの言葉が1行目に無く2〜5行目にあれば、
  # その行を見出しとみなし、上の行は読まない(title_rows に何行飛ばしたかを持つ)
  def skip_title_rows
    return if header_roles(@table.first)

    # 2〜5行目は、見出しの言葉が2つ以上ある行だけを見出しとみなす(名前が「名」1文字の人などの行を見出しと取り違えない)
    index = (1...[ TITLE_SEARCH_ROWS, @table.size ].min).find { |i| header_roles(@table[i])&.compact.to_a.size.to_i >= 2 }
    return unless index

    @title_rows = index
    @table = @table.drop(index)
  end

  # 同じ役が2つの列にある・名前の列が無い を知らせる
  def check_columns
    @columns.tally.each do |role, count|
      next if role == "skip" || count < 2

      @warnings << "「#{ROLES[role]}」が#{count}つの列で選ばれています。1つにしてください（いまは左の列で読んでいます）。"
    end
    unless @columns.include?("name") || @columns.include?("last_name")
      @warnings << "名前の列を選んでください（「氏名」か、「姓」と「名」）。"
    end
  end

  # タブがあればタブで、無ければカンマ(全角も)で区切る。エクセルが付ける前後の " は外す
  def split_line(line)
    return line.split("\t", -1).map { |cell| normalize_text(cell) } if @csv

    cells = line.include?("\t") ? line.split("\t", -1) : line.split(/[,，]/, -1)
    cells.map { |cell| normalize_text(cell.to_s.strip.delete_prefix('"').delete_suffix('"')) }
  end

  # 1行目が見出しなら、列ごとの役の配列を返す(見出しの言葉でない列は nil)。見出しでなければ nil
  def header_roles(cells)
    roles = cells.map { |cell| HEADER_ROLES[self.class.header_key(cell)] }
    seen = []
    roles = roles.map { |role| role && !seen.include?(role) ? (seen << role).last : nil }
    return nil unless (roles & %w[name last_name first_name employee_number]).any?

    roles
  end

  # pair: 姓・名の2列を推測してよいか(見出しが無いときだけ)
  def guess_columns(lines, width, pair: true)
    return [ "name" ] if width == 1

    values = Array.new(width) { |index| lines.map { |cells| cells[index].to_s }.reject(&:blank?) }
    roles = Array.new(width, "skip")
    number_index = (0...width).find do |index|
      column = values[index]
      column.any? && column.count { |value| number_like?(value) } * 2 >= column.size &&
        !serial?(column) && !small_numbers?(column) && !phone?(column)
    end
    roles[number_index] = "employee_number" if number_index
    # どの値も「社員」「アルバイト」「派遣」などの列は区分
    type_index = (0...width).find do |index|
      index != number_index && values[index].any? &&
        values[index].all? { |value| STAFF_TYPE_GUESS_WORDS.include?(self.class.header_key(value)) }
    end
    roles[type_index] = "staff_type" if type_index

    # 名前・所属先は、空でない値があり、数字だけ・電話番号ではない列から選ぶ(連番・年齢・電話の列は使わない)
    rest = (0...width).reject do |index|
      index == number_index || index == type_index || values[index].empty? ||
        values[index].all? { |value| digits?(value) } || phone?(values[index])
    end
    return roles if rest.empty?

    if pair && name_pair?(values, rest)
      roles[rest[0]] = "last_name"
      roles[rest[1]] = "first_name"
      rest = rest.drop(2)
    else
      roles[rest.shift] = "name"
    end
    kana_indexes = rest.select { |index| values[index].all? { |value| kana?(value) } }.first(2)
    if roles.include?("last_name") && kana_indexes.size == 2 && kana_indexes[1] == kana_indexes[0] + 1
      roles[kana_indexes[0]] = "kana_last"
      roles[kana_indexes[1]] = "kana_first"
    else
      kana_indexes = kana_indexes.first(1)
      roles[kana_indexes[0]] = "name_kana" if kana_indexes.any?
    end
    branch_index = (rest - kana_indexes).first
    roles[branch_index] = "branch_name" if branch_index
    roles
  end

  def digits?(value) = value.unicode_normalize(:nfkc).match?(/\A\d+\z/)

  # 1, 2, 3… と1ずつ増える列(エクセルの行番号・No. の列)
  def serial?(column)
    return false unless column.all? { |value| digits?(value) }

    numbers = column.map { |value| value.unicode_normalize(:nfkc).to_i }
    numbers.first == 1 && numbers.each_cons(2).all? { |a, b| b == a + 1 }
  end

  # 2桁以下の数字だけの列(年齢・班の番号など)
  def small_numbers?(column) = column.all? { |value| value.unicode_normalize(:nfkc).match?(/\A\d{1,2}\z/) }

  # 電話番号らしい値が半分以上の列
  def phone?(column)
    column.any? && column.count { |value| value.unicode_normalize(:nfkc).tr(HYPHENS, "-").match?(PHONE_PATTERN) } * 2 >= column.size
  end

  # 姓と名の2列らしい: 並んだ2列がどの行も1〜3文字の漢字で、2列目に同じ値がくり返し出ず(くり返すなら所属先らしい)、
  # その右に所属先などの列がもう1つある。迷う形(2列だけ・カナ・くり返し)は、今までどおり氏名＋所属先として読む
  def name_pair?(values, rest)
    return false unless rest.size >= 3 && rest[1] == rest[0] + 1

    first, second = values[rest[0]], values[rest[1]]
    [ first, second ].all? { |column| column.any? && column.all? { |value| value.match?(/\A[\p{Han}々]{1,3}\z/) } } &&
      second.uniq.size == second.size
  end

  def kana?(value) = value.unicode_normalize(:nfkc).match?(/\A[ぁ-ゖァ-ヶー ]+\z/)

  def number_like?(value) = value.unicode_normalize(:nfkc).tr(HYPHENS, "-").match?(EMPLOYEE_NUMBER_PATTERN)

  def normalize_text(value) = value.to_s.tr("　", " ").gsub(/[[:space:]]+/, " ").strip

  def normalize_number(value)
    value = normalize_text(value)
    value.unicode_normalize(:nfkc).tr(HYPHENS, "-").strip
  end

  # ふりがなは、ひらがな・カタカナでなければ捨てる(登録のときに止まらないように)
  def normalize_kana(value)
    kana = normalize_text(value).unicode_normalize(:nfkc).tr("ァ-ヶ", "ぁ-ゖ")
    kana.match?(/\A[ぁ-ゖー ]+\z/) ? kana : ""
  end
end
