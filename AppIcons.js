// Keep icon lookup independent of the host's menu-only app library.
function iconSource(icon, iconPath, fileUrl) {
  var value = String(icon || "")
  if (value.indexOf("file://") === 0 || value.indexOf("image://") === 0) return value
  if (value.charAt(0) === "/") return fileUrl(value)
  var themed = value ? iconPath(value, true) : ""
  return themed || iconPath("application-x-executable", true)
}

if (typeof module !== "undefined") module.exports = { iconSource: iconSource }
