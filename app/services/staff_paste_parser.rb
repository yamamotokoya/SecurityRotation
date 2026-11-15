# エクセルの名簿をコピーして貼り付けた文字を、スタッフ1人ずつの行に分ける。
# (AIは使わない。読んだ結果は確認画面で直してから登録する)
#
# - 区切りはタブ(エクセルからのコピー)。タブが無い行は、カンマ区切りも受ける。1列だけなら名前だけ。
# - 1行目が見出し(「社員番号」「氏名」「名前」「所属先」「ふりがな」など。CSV の取り込みと同じ)なら、その並びで読む。
# - 見出しが無いとき: 1列なら名前。2列以上なら、数字(と英字・ハイフン)だけの列を社員番号、
#   残りの最初の列を名前、その次の列を所属先とみなす(推測なので、確認画面で直してもらう)。
#   ただし 1,2,3… と1ずつ増える列(連番)や、2桁以下の数字だけの列(年齢など)は社員番号とみなさない。
#   数字だけの列は名前・所属先にもしない。
# - 空行・前後の空白は除く。全角スペースは半角にそろえる。
# - MAX_ROWS 行より多いときは読まない(too_many? が true)。
class StaffPasteParser
  MAX_ROWS = 200
  MAX_BYTES = 50_000
  MAX_LENGTH = 50

  HEADERS = {
    "employee_number" => %w[社員番号 社員コード 社員no 社員No 社員NO employee_number],
    "name" => %w[氏名 名前 お名前 name],
    "name_kana" => %w[ふりがな フリガナ よみがな ヨミガナ name_kana],
    "branch_name" => %w[所属先 所属 支社名 支社 会社名 branch_name]
  }.freeze

  # 社員番号らしい値(数字を含み、英数字とハイフンだけ)
  EMPLOYEE_NUMBER_PATTERN = /\A(?=.*\d)[0-9A-Za-z\-]+\z/

  attr_reader :rows

  def initialize(text)
    @text = text.to_s
    @rows = []
    @too_many = false
    @too_long = @text.bytesize > MAX_BYTES
    parse unless @too_long
  end

  def too_many? = @too_many
  def too_long? = @too_long
  def empty? = rows.empty?

  private

  def parse
    lines = @text.sub("﻿", "").split(/\r\n|\r|\n/).map { |line| split_line(line) }.reject { |cells| cells.all?(&:blank?) }
    return if lines.empty?

    columns = header_columns(lines.first)
    if columns
      lines = lines.drop(1)
    else
      columns = guess_columns(lines)
    end

    if lines.size > MAX_ROWS
      @too_many = true
      return
    end

    @rows = lines.filter_map do |cells|
      row = columns.to_h { |key, index| [ key, index && cells[index].to_s ] }
      row = {
        "employee_number" => normalize_number(row["employee_number"]),
        "name" => normalize_text(row["name"]),
        "branch_name" => normalize_text(row["branch_name"]),
        "name_kana" => normalize_kana(row["name_kana"])
      }
      row if row["name"].present? || row["employee_number"].present?
    end
  end

  # タブがあればタブで、無ければカンマ(全角も)で区切る。エクセルが付ける前後の " は外す
  def split_line(line)
    cells = line.include?("\t") ? line.split("\t", -1) : line.split(/[,，]/, -1)
    cells.map { |cell| normalize_text(cell.to_s.strip.delete_prefix('"').delete_suffix('"')) }
  end

  # 1行目が見出しなら、項目 => 何列目 を返す。見出しでなければ nil
  def header_columns(cells)
    found = {}
    cells.each_with_index do |cell, index|
      key = HEADERS.find { |_, words| words.any? { |word| word.casecmp?(cell.to_s.delete(" ")) } }&.first
      found[key] ||= index if key
    end
    return nil unless found.key?("name") || found.key?("employee_number")

    HEADERS.keys.to_h { |key| [ key, found[key] ] }
  end

  def guess_columns(lines)
    width = lines.map(&:size).max
    return { "employee_number" => nil, "name" => 0, "branch_name" => nil, "name_kana" => nil } if width == 1

    values = (0...width).to_h { |index| [ index, lines.map { |cells| cells[index].to_s }.reject(&:blank?) ] }
    number_index = (0...width).find do |index|
      column = values[index]
      column.any? && column.count { |value| number_like?(value) } * 2 >= column.size &&
        !serial?(column) && !small_numbers?(column)
    end
    # 名前・所属先は、空でない値があり、数字だけではない列から選ぶ(連番・年齢の列は使わない)
    rest = (0...width).reject do |index|
      index == number_index || values[index].empty? || values[index].all? { |value| digits?(value) }
    end
    { "employee_number" => number_index, "name" => rest[0], "branch_name" => rest[1], "name_kana" => nil }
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

  def number_like?(value) = value.unicode_normalize(:nfkc).tr("‐‑‒–—―−ー", "-").match?(EMPLOYEE_NUMBER_PATTERN)

  def normalize_text(value) = value.to_s.tr("　", " ").gsub(/[[:space:]]+/, " ").strip

  def normalize_number(value)
    value = normalize_text(value)
    value.unicode_normalize(:nfkc).tr("‐‑‒–—―−ー", "-").strip
  end

  # ふりがなは、ひらがな・カタカナでなければ捨てる(登録のときに止まらないように)
  def normalize_kana(value)
    kana = normalize_text(value).unicode_normalize(:nfkc).tr("ァ-ヶ", "ぁ-ゖ")
    kana.match?(/\A[ぁ-ゖー ]+\z/) ? kana : ""
  end
end
