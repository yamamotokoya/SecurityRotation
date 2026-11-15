require "test_helper"

class StaffCsvReaderTest < ActiveSupport::TestCase
  def upload(content, name = "roster.csv")
    Rack::Test::UploadedFile.new(StringIO.new(content), "text/csv", original_filename: name)
  end

  def read(content, name = "roster.csv") = StaffCsvReader.call(upload(content, name))

  test "BOM 付き UTF-8 を読み、タブ区切りの文字にする" do
    assert_equal "社員番号\t氏名\n1001\t鈴木 一郎", read("﻿社員番号,氏名\r\n1001,鈴木 一郎\r\n")
  end

  test "Shift_JIS(CP932)を読む。機種依存文字(①・髙)も読める" do
    assert_equal "氏名\t所属\n髙橋 ①\t東京", read("氏名,所属\r\n髙橋 ①,東京\r\n".encode("CP932").b)
  end

  test "セルの中のカンマ・改行・引用符・タブを、列を崩さずに読む" do
    text = read(%(氏名,備考,所属\n"山田 太郎","カンマ,あり\n改行あり","A""警備"\n"佐藤\t花子",,B\n))
    assert_equal "氏名\t備考\t所属\n山田 太郎\tカンマ,あり 改行あり\tA\"警備\n佐藤 花子\t\tB", text
  end

  test "エクセルのファイル・大きすぎるファイル・崩れた CSV は読まずに知らせる" do
    assert_raises(StaffCsvReader::Error, match: /CSV UTF-8/) { read("PK", "名簿.xlsx") }
    assert_raises(StaffCsvReader::Error, match: /200KBまで/) { read("あ" * 70_000) }
    assert_raises(StaffCsvReader::Error, match: /CSVの形が崩れていて/) { read(%(氏名\n"閉じない,1\n)) }
    assert_raises(StaffCsvReader::Error, match: /CSVファイルを選んでください/) { StaffCsvReader.call(nil) }
  end

  test "改行(\\r だけ・\\r\\n)をそろえ、引用符の混ざったセルも断らずに読む" do
    assert_equal "氏名\t所属\n山田\tA\n佐藤\tB", read("氏名,所属\r山田,A\r\n佐藤,B\r")
    assert_equal "氏名\t所属\n山田 \"太\"郎\tA", read(%(氏名,所属\n山田 "太"郎,A\n))
  end

  test "列が1つの CSV のセル内カンマは、パーサーでも分けない" do
    text = read(%(氏名\n"山田,太郎"\n))
    assert_equal "氏名\n山田,太郎", text
    assert_equal [ "山田,太郎" ], StaffPasteParser.new(text, csv: true).rows.map { |row| row["name"] }
  end

  test "中身がエクセル・UTF-16・PDF なら、拡張子が .csv でも読まずに知らせる" do
    assert_raises(StaffCsvReader::Error, match: /エクセルのファイル/) { read("PK\x03\x04abc".b) }
    assert_raises(StaffCsvReader::Error, match: /エクセルのファイル/) { read("\xD0\xCF\x11\xE0abc".b) }
    assert_raises(StaffCsvReader::Error, match: /CSV ではないファイル/) { read("\xFF\xFEa\x00".b) }
    assert_raises(StaffCsvReader::Error, match: /CSV ではないファイル/) { read("%PDF-1.4".b) }
  end
end
