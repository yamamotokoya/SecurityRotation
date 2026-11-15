require "csv"

# 名簿の CSV ファイルを読み、貼り付けと同じ「タブ区切りの文字」に直す(StaffPasteParser にそのまま渡す)。
# - 文字コードは、BOM 付き UTF-8・UTF-8・Shift_JIS(Windows のエクセルの CSV。CP932 として読む)を見分ける。
# - 列の分け方は Ruby の CSV に任せる(セルの中のカンマ・改行・"" に対応)。セルの中のタブ・改行は空白にする。
# - エクセルのファイル(.xlsx/.xls)や、CSV ではないファイル(中身の先頭で見分ける)は読まない。大きすぎるファイルは読まない(StaffPasteParser::MAX_BYTES)。
# - 改行(\r\n・\r)は \n にそろえる。引用符の混ざったセルも断らずに読む(liberal_parsing)。
# 読めないときは Error(画面に出す日本語のお知らせつき)を起こす。
class StaffCsvReader
  class Error < StandardError; end

  EXCEL_MESSAGE = "エクセルのファイルはそのままでは読めません。エクセルで「名前を付けて保存」から「CSV UTF-8（コンマ区切り）」で保存してから選んでください。".freeze
  NOT_CSV_MESSAGE = "CSV ではないファイルのようです。エクセルで「名前を付けて保存」から「CSV UTF-8（コンマ区切り）」で保存してから選んでください。".freeze
  # 中身の先頭で見分ける: エクセル(.xlsx は zip・.xls は古い形式)と、UTF-16 のテキスト・PDF
  EXCEL_SIGNATURES = [ "PK\x03\x04".b, "\xD0\xCF\x11\xE0".b ].freeze
  NOT_CSV_SIGNATURES = [ "\xFF\xFE".b, "\xFE\xFF".b, "%PDF".b ].freeze

  def self.call(file) = new(file).call

  def initialize(file)
    @file = file
  end

  def call
    raise Error, "CSVファイルを選んでください。" unless @file.respond_to?(:read) && @file.respond_to?(:original_filename)
    raise Error, EXCEL_MESSAGE if File.extname(@file.original_filename.to_s).downcase.in?(%w[.xlsx .xls .xlsm])
    raise Error, too_large_message if @file.size > StaffPasteParser::MAX_BYTES

    bytes = @file.read.to_s.b
    raise Error, EXCEL_MESSAGE if EXCEL_SIGNATURES.any? { |signature| bytes.start_with?(signature) }
    raise Error, NOT_CSV_MESSAGE if NOT_CSV_SIGNATURES.any? { |signature| bytes.start_with?(signature) }

    rows = CSV.parse(decode(bytes).gsub(/\r\n?/, "\n"), liberal_parsing: true)
    rows.map { |cells| cells.map { |cell| cell.to_s.gsub(/[\t\r\n]+/, " ") }.join("\t") }.join("\n")
  rescue CSV::MalformedCSVError
    raise Error, "CSVの形が崩れていて読めませんでした。エクセルで「CSV UTF-8（コンマ区切り）」で保存し直してから選んでください。"
  end

  def too_large_message
    "名簿のファイルが大きすぎます（#{StaffPasteParser::MAX_BYTES / 1000}KBまで）。何回かに分けて取り込んでください。"
  end

  private

  def decode(bytes)
    text = bytes.dup.force_encoding("UTF-8").delete_prefix("﻿")
    return text if text.valid_encoding?

    bytes.encode("UTF-8", "CP932", invalid: :replace, undef: :replace, replace: "")
  end
end
