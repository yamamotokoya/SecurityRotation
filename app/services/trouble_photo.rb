# トラブル報告の写真を、保存する前に整える(TroubleReport の写真の決まりは、あちらの先頭にも書いている)
#
# ■ 受け付ける写真
# - スマホで撮った写真: JPEG・PNG・HEIC/HEIF(iPhone)・WebP。中身の先頭のバイトで見分ける
#   (ファイル名の拡張子や、ブラウザが言う種類は信じない)
# - 1枚 MAX_BYTES(10MB)まで。最近のスマホの写真は大きくても 5〜8MB ほどなので、そのまま選べる
# - 縦横の画素数が MAX_PIXELS を超えるものは受け付けない(開くだけでサーバーが重くなる画像を防ぐ)
#
# ■ 位置情報を残さない(元の写真は保存しない)
# 写真には、撮った場所の緯度・経度(EXIF の GPS)や、スマホの機種などが入っていることがある。
# 現場の場所が分かってしまうと困る取引先もあるので、保存する前に作り直した版だけを残し、元の写真は捨てる。
# - 本番(libvips あり): 長いほうの辺を LONG_SIDE(1600px)までに縮め、向きを直してから、
#   JPEG(画質 QUALITY)で書き出し直す。そのとき EXIF・XMP などの付いている情報はすべて落とす
#   → 1枚 200〜500KB ほどになり、VPS の小さいディスクでも長く持つ。画面で見るには十分な大きさ
#   白黒の写真・透明の部分がある PNG は、白地に重ねてから書き出す
# - 本番で libvips が読めないとき: 写真を受け付けない(「いまは写真を保存できません」と断る)。
#   縮めずに残すと、ディスクを食い、写真の中に入れ子になった別の画像の情報も残りうるため
# - 手元で libvips が無いとき(開発・テストだけ): 縮めずに、JPEG と PNG から付いている情報の部分だけを
#   切り取って残す。JPEG は画像の終わり(EOI)で切り、その後ろに付いた別の画像(MPF の副画像など)は捨てる。
#   写真の向きの情報も消えるので、横向きに見えることがある。HEIC・WebP は受け付けない
# - ブラウザでも、送る前に長い辺 1600px の JPEG に作り直している(photo_pick_controller.js。回線とサーバーの
#   メモリを軽くするため)。作り直せなかったときは元の写真が届くので、ここでの作り直しはいつも行う
class TroublePhoto
  MAX_BYTES = 10.megabytes
  MAX_PIXELS = 100_000_000 # 1億画素(1万×1万)
  LONG_SIDE = 1600
  QUALITY = 80

  class Invalid < StandardError; end

  KIND_ERROR = "写真（JPEG・PNG・HEIC）を選んでください。"
  UNREADABLE = "読み込めない写真がありました。別の写真を選ぶか、JPEG で送ってください。"
  UNAVAILABLE = "いまは写真を保存できません。写真を外して送ってください。"

  class << self
    # テストで「libvips が無い」「本番と同じく予備の道を使わない」を試せるよう、外から切り替えられるようにしておく
    attr_writer :vips, :fallback_allowed

    # libvips が無いときの予備の道を使ってよいか(開発・テストだけ)
    def fallback_allowed?
      @fallback_allowed.nil? ? !Rails.env.production? : @fallback_allowed
    end

    def vips?
      return @vips unless @vips.nil?

      @vips = begin
        require "vips"
        true
      rescue LoadError
        false
      end
    end

    # 送られた写真(ActionDispatch::Http::UploadedFile)から、添付に使う中身を作る。
    # だめなときは Invalid(画面に出す日本語の理由つき)
    def prepare(upload, index: 1)
      raise Invalid, "写真は1枚#{MAX_BYTES / 1.megabyte}MBまでにしてください。" if upload.size > MAX_BYTES

      kind = sniff(File.binread(upload.path, 32))
      raise Invalid, KIND_ERROR unless kind

      data, content_type, width, height =
        if vips? then remake_with_vips(upload.path)
        elsif fallback_allowed? then strip_without_vips(File.binread(upload.path), kind)
        else
          Rails.logger.error("[TroublePhoto] libvips を読めないため、写真を受け付けませんでした")
          raise Invalid, UNAVAILABLE
        end
      extension = content_type == "image/png" ? "png" : "jpg"
      {
        io: StringIO.new(data),
        filename: "photo-#{index}.#{extension}",
        content_type:,
        identify: false,
        # analyzed: 中身を調べ直す仕事(libvips が要る)を走らせない
        metadata: { analyzed: true, width:, height:, location_removed: true }.compact
      }
    end

    # 先頭のバイトから写真の種類を見分ける
    def sniff(head)
      head = head.to_s.b
      if head.start_with?("\xFF\xD8\xFF".b) then :jpeg
      elsif head.start_with?("\x89PNG\r\n\x1A\n".b) then :png
      elsif head.byteslice(0, 4) == "RIFF" && head.byteslice(8, 4) == "WEBP" then :webp
      elsif head.byteslice(4, 4) == "ftyp" && %w[heic heix hevc hevx heim heis mif1 msf1].include?(head.byteslice(8, 4))
        :heic
      end
    end

    private

    def remake_with_vips(path)
      header = Vips::Image.new_from_file(path, access: :sequential)
      raise Invalid, "大きすぎる写真がありました。別の写真を選んでください。" if header.width * header.height > MAX_PIXELS

      # thumbnail は、写真の向き(EXIF の向き)に合わせて回してから縮める。小さい写真は大きくしない
      image = Vips::Image.thumbnail(path, LONG_SIDE, height: LONG_SIDE, size: :down)
      # 透明の部分は白地に重ねる(白黒+透明なら帯は2つ、色+透明なら4つ。背景の値は色の帯の数に合わせる)
      image = image.flatten(background: Array.new(image.bands - 1, 255)) if image.has_alpha?
      image = image.colourspace(:srgb) unless %i[srgb b_w].include?(image.interpretation)
      # 付いている情報(EXIF・XMP・IPTC など)をすべて落とす。libvips 8.15 からは keep、それより前は strip
      strip = Vips.at_least_libvips?(8, 15) ? { keep: :none } : { strip: true }
      [ image.jpegsave_buffer(Q: QUALITY, **strip), "image/jpeg", image.width, image.height ]
    rescue Vips::Error
      raise Invalid, UNREADABLE
    end

    def strip_without_vips(data, kind)
      case kind
      when :jpeg then [ strip_jpeg(data), "image/jpeg", nil, nil ]
      when :png then [ strip_png(data), "image/png", nil, nil ]
      else raise Invalid, "この形式の写真は、いまは受け付けられません。JPEG か PNG で送ってください。"
      end
    end

    # JPEG の区切り(マーカー)を順に見て、APP1(EXIF・XMP。位置情報はここ)・APP3〜APP13・APP15・
    # コメントを捨てる。残すのは JFIF(APP0)・色の情報(APP2)・Adobe(APP14)と、画像そのもの
    DROP_JPEG_MARKERS = ([ 0xE1, 0xEF, 0xFE ] + (0xE3..0xED).to_a).freeze

    def strip_jpeg(data)
      data = data.b
      out = "\xFF\xD8".b
      i = 2
      while i + 4 <= data.bytesize
        raise Invalid, UNREADABLE unless data.getbyte(i) == 0xFF

        marker = data.getbyte(i + 1)
        if marker == 0xFF # 詰め物
          i += 1
        elsif marker == 0xDA # ここから先は画像そのもの。画像の終わり(EOI = FF D9)で切る
          # 画像のデータの中では FF のあとに 00 が入るので、最初に出てくる FF D9 が画像の終わり。
          # その後ろに付いた別の画像(MPF の副画像など。そちらにも EXIF が入っている)は捨てる
          eoi = data.index("\xFF\xD9".b, i + 2)
          raise Invalid, UNREADABLE unless eoi

          return out << data.byteslice(i, eoi + 2 - i)
        elsif marker == 0x01 || (0xD0..0xD7).cover?(marker)
          out << data.byteslice(i, 2)
          i += 2
        else
          length = data.byteslice(i + 2, 2).unpack1("n")
          raise Invalid, UNREADABLE if length < 2 || i + 2 + length > data.bytesize

          out << data.byteslice(i, length + 2) unless DROP_JPEG_MARKERS.include?(marker)
          i += 2 + length
        end
      end
      raise Invalid, UNREADABLE
    end

    # PNG の塊(チャンク)のうち、EXIF(eXIf)・文字の情報(tEXt・zTXt・iTXt)・日時(tIME)を捨てる
    DROP_PNG_CHUNKS = %w[eXIf tEXt zTXt iTXt tIME].freeze

    def strip_png(data)
      data = data.b
      out = data.byteslice(0, 8)
      i = 8
      while i + 12 <= data.bytesize
        length = data.byteslice(i, 4).unpack1("N")
        type = data.byteslice(i + 4, 4)
        raise Invalid, UNREADABLE if i + 12 + length > data.bytesize

        out << data.byteslice(i, 12 + length) unless DROP_PNG_CHUNKS.include?(type)
        return out if type == "IEND"

        i += 12 + length
      end
      raise Invalid, UNREADABLE
    end
  end
end
