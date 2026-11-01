// data-turbo-confirm の確認を、ブラウザ標準の confirm() ではなくページ内の
// ダイアログで出す。アプリ内ブラウザ(LINE など)では confirm() が表示されずに
// 「キャンセル」扱いになり、確認付きのボタンが押せなくなるため。
import { Turbo } from "@hotwired/turbo-rails"

function buildDialog() {
  const dialog = document.createElement("dialog")
  dialog.className = "confirm-dialog"
  dialog.innerHTML = `
    <form method="dialog">
      <p class="confirm-dialog-message"></p>
      <div class="confirm-dialog-actions">
        <button value="cancel" class="btn btn-outline">キャンセル</button>
        <button value="ok" class="btn btn-primary">OK</button>
      </div>
    </form>`
  return dialog
}

Turbo.config.forms.confirm = (message) => {
  const dialog = buildDialog()
  dialog.querySelector(".confirm-dialog-message").textContent = message
  document.body.appendChild(dialog)

  return new Promise((resolve) => {
    // Esc キーや外側のクリックで閉じたときは returnValue が空 = キャンセル
    dialog.addEventListener("close", () => {
      resolve(dialog.returnValue === "ok")
      dialog.remove()
    }, { once: true })
    dialog.addEventListener("click", (event) => {
      if (event.target === dialog) dialog.close()
    })
    dialog.showModal()
    dialog.querySelector('button[value="ok"]').focus()
  })
}
