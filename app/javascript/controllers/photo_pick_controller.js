import { Controller } from "@hotwired/stimulus"

// トラブル報告の写真: 送る前にブラウザで縮めてから送り、選んだ枚数を知らせる。
// - 長い辺を 1600px までに縮めた JPEG に作り直す(canvas で描き直すので、撮った場所の位置情報も送る前に落ちる)。
//   遅い回線でも早く送れ、サーバー(メモリの小さい VPS)の手間も減る
// - 作り直せなかった写真(ブラウザが開けない HEIC など)は、元の写真のまま送り、サーバーで縮める
// - 多すぎる・大きすぎるときは、送る前に知らせる。最後の確かめはサーバー側(TroublePhoto)
const LONG_SIDE = 1600
const QUALITY = 0.8

export default class extends Controller {
  static targets = ["input", "status", "submit"]

  connect() {
    this.defaultText = this.statusTarget.textContent
  }

  async check() {
    if (this.busy) return
    const input = this.inputTarget
    const originals = Array.from(input.files || [])
    const maxCount = Number(input.dataset.maxCount)

    if (originals.length > maxCount) {
      this.show(`写真は${maxCount}枚までです。選び直してください（いま${originals.length}枚）。`, true)
      return
    }
    if (originals.length === 0) {
      this.show(this.defaultText, false)
      return
    }

    this.busy = true
    this.setSubmitting(true)
    this.show(`${originals.length}枚の写真を縮めています…`, false)
    try {
      const resized = await Promise.all(originals.map((file, index) => this.shrink(file, index)))
      if (resized.some((file, index) => file !== originals[index]) && typeof DataTransfer !== "undefined") {
        const transfer = new DataTransfer()
        resized.forEach((file) => transfer.items.add(file))
        input.files = transfer.files
      }
    } catch (_error) {
      // 縮められなくても、元の写真のまま送る(サーバーで縮める)
    } finally {
      this.busy = false
      this.setSubmitting(false)
    }
    this.report()
  }

  report() {
    const input = this.inputTarget
    const files = Array.from(input.files || [])
    const maxBytes = Number(input.dataset.maxBytes)
    if (files.some((file) => file.size > maxBytes)) {
      this.show(`1枚${Math.round(maxBytes / 1024 / 1024)}MBまでです。大きすぎる写真があります。`, true)
    } else {
      this.show(`${files.length}枚を選んでいます。位置情報は消してから保存します。`, false)
    }
  }

  // 1枚を縮めた JPEG にする。できなければ元のファイルを返す
  async shrink(file, index) {
    if (!file.type.startsWith("image/") || typeof createImageBitmap !== "function") return file
    let bitmap
    try {
      bitmap = await createImageBitmap(file, { imageOrientation: "from-image" })
    } catch (_error) {
      return file
    }
    const scale = Math.min(1, LONG_SIDE / Math.max(bitmap.width, bitmap.height))
    const width = Math.max(1, Math.round(bitmap.width * scale))
    const height = Math.max(1, Math.round(bitmap.height * scale))
    const canvas = document.createElement("canvas")
    canvas.width = width
    canvas.height = height
    const context = canvas.getContext("2d")
    if (!context) return file
    context.fillStyle = "#FFFFFF" // 透明の部分は白にする
    context.fillRect(0, 0, width, height)
    context.drawImage(bitmap, 0, 0, width, height)
    bitmap.close?.()
    const blob = await new Promise((resolve) => canvas.toBlob(resolve, "image/jpeg", QUALITY))
    if (!blob || blob.size === 0) return file
    return new File([blob], `photo-${index + 1}.jpg`, { type: "image/jpeg", lastModified: Date.now() })
  }

  show(message, bad) {
    this.statusTarget.textContent = message
    this.statusTarget.classList.toggle("text-danger", bad)
    this.inputTarget.setCustomValidity(bad ? message : "")
  }

  // 縮めている間は送れないようにする
  setSubmitting(busy) {
    if (this.hasSubmitTarget) this.submitTarget.disabled = busy
  }
}
