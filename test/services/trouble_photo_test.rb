require "test_helper"

# 写真は保存の前に作り直し、位置情報(EXIF の GPS など)を残さない(TroublePhoto の先頭)。
# 手元に libvips があれば縮めて JPEG にし直す道、無ければ付いている情報だけを切り取る道を通る
class TroublePhotoTest < ActiveSupport::TestCase
  def upload(name, type) = Rack::Test::UploadedFile.new(file_fixture(name).to_s, type)

  test "本番で写真を縮める部品(ruby-vips)が入っている(image_processing 2 からは自動で入らない)" do
    assert Gem.loaded_specs.key?("ruby-vips"), "Gemfile に ruby-vips が無いと、本番で写真を受け付けなくなる"
  end

  test "JPEG の位置情報(EXIF)を残さない" do
    assert_includes file_fixture("trouble_photo_with_gps.jpg").binread, "Exif\x00\x00".b
    data = TroublePhoto.prepare(upload("trouble_photo_with_gps.jpg", "image/jpeg"))[:io].read
    assert data.start_with?("\xFF\xD8".b)
    assert_not_includes data, "Exif\x00\x00".b
    assert_not_includes data, "GPS"
  end

  test "PNG の位置情報(eXIf)と文字の情報を残さない" do
    original = file_fixture("trouble_photo_with_gps.png").binread
    assert_includes original, "eXIf"
    assert_includes original, "GPS 35.7203"
    data = TroublePhoto.prepare(upload("trouble_photo_with_gps.png", "image/png"))[:io].read
    assert_not_includes data, "eXIf"
    assert_not_includes data, "GPS"
  end

  test "写真でないものは、拡張子や種類の名乗りに関係なく受け付けない" do
    file = Tempfile.new([ "x", ".jpg" ])
    file.write("GIF89a....")
    file.flush
    error = assert_raises(TroublePhoto::Invalid) { TroublePhoto.prepare(Rack::Test::UploadedFile.new(file.path, "image/jpeg")) }
    assert_equal "写真（JPEG・PNG・HEIC）を選んでください。", error.message
  ensure
    file&.close!
  end

  test "途中で切れた JPEG は受け付けない" do
    file = Tempfile.new([ "x", ".jpg" ])
    file.binmode
    file.write(file_fixture("trouble_photo_with_gps.jpg").binread.byteslice(0, 40))
    file.flush
    assert_raises(TroublePhoto::Invalid) { TroublePhoto.prepare(Rack::Test::UploadedFile.new(file.path, "image/jpeg")) }
  ensure
    file&.close!
  end

  test "種類は中身の先頭で見分ける" do
    assert_equal :jpeg, TroublePhoto.sniff("\xFF\xD8\xFF\xE0".b)
    assert_equal :png, TroublePhoto.sniff("\x89PNG\r\n\x1A\n".b)
    assert_equal :heic, TroublePhoto.sniff("\x00\x00\x00\x18ftypheic".b)
    assert_equal :webp, TroublePhoto.sniff("RIFF\x00\x00\x00\x00WEBP".b)
    assert_nil TroublePhoto.sniff("<svg")
  end

  test "JPEG は画像の終わり(EOI)で切り、後ろに付いた別の画像(MPF の副画像など)の EXIF を残さない" do
    jpeg = file_fixture("trouble_photo_with_gps.jpg").binread
    file = Tempfile.new([ "mpf", ".jpg" ])
    file.binmode
    file.write(jpeg + jpeg) # 後ろに GPS つきの画像をもう1つつなげる
    file.flush
    TroublePhoto.vips = false
    data = TroublePhoto.prepare(Rack::Test::UploadedFile.new(file.path, "image/jpeg"))[:io].read
    assert_not_includes data, "Exif\x00\x00".b
    assert data.end_with?("\xFF\xD9".b)
    assert_equal 1, data.scan("\xFF\xD8\xFF".b).size
  ensure
    TroublePhoto.vips = nil
    file&.close!
  end

  test "本番(予備の道を使わない)で libvips が無いときは受け付けない" do
    TroublePhoto.vips = false
    TroublePhoto.fallback_allowed = false
    error = assert_raises(TroublePhoto::Invalid) { TroublePhoto.prepare(upload("trouble_photo_with_gps.jpg", "image/jpeg")) }
    assert_equal "いまは写真を保存できません。写真を外して送ってください。", error.message
  ensure
    TroublePhoto.vips = nil
    TroublePhoto.fallback_allowed = nil
  end

  test "予備の道を使ってよいのは、本番以外だけ" do
    assert TroublePhoto.fallback_allowed?
    Rails.stub(:env, ActiveSupport::EnvironmentInquirer.new("production")) do
      assert_not TroublePhoto.fallback_allowed?
    end
  end
end
