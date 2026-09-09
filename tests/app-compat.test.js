const { test } = require("node:test")
const assert = require("node:assert/strict")
const search = require("../AppSearch.js")
const icons = require("../AppIcons.js")

const entries = [
  { id: "code", name: "Visual Studio Code", genericName: "Text Editor", keywords: ["Development"] },
  { id: "firefox", name: "Firefox", comment: "Browse the web" },
  { id: "hidden", name: "Hidden", noDisplay: true },
  { id: "excluded", name: "Excluded" }
]

test("local catalog works without a shell and honors visibility filters", () => {
  const rows = search.sortedEntries(entries, "", entry => entry.id === "excluded")
  assert.deepEqual(rows.map(row => row.entry.id), ["firefox", "code"])
  assert.deepEqual(search.sortedEntries([], ""), [])
})

test("local search matches names, metadata, acronyms and multiple terms", () => {
  for (const query of ["code", "text editor", "development", "vsc", "studio development"]) {
    assert.deepEqual(search.sortedEntries(entries, query).map(row => row.entry.id), ["code"])
  }
  assert.deepEqual(search.sortedEntries(entries, "web").map(row => row.entry.id), ["firefox"])
  assert.equal(search.sortedEntries(entries, "no such app").length, 0)
  const rows = search.sortedEntries([{ id: "b", name: "My Firefox" }, entries[1]], "firefox")
  assert.equal(rows[0].entry.id, "firefox")
  assert.ok(rows[0].score > rows[1].score)
})

test("icons resolve themed names, paths and URLs without a host library", () => {
  const lookup = (name, missing) => {
    assert.equal(missing, true)
    return name === "missing" ? "" : "image://icon/" + name
  }
  const fileUrl = path => "file://" + encodeURI(path).replace(/#/g, "%23")
  const resolve = icon => icons.iconSource(icon, lookup, fileUrl)
  assert.equal(resolve("firefox"), "image://icon/firefox")
  assert.equal(resolve("/tmp/my icon#1.svg"), "file:///tmp/my%20icon%231.svg")
  assert.equal(resolve("file:///tmp/icon.svg"), "file:///tmp/icon.svg")
  assert.equal(resolve("image://icon/code"), "image://icon/code")
  assert.equal(resolve("missing"), "image://icon/application-x-executable")
  assert.equal(resolve(""), "image://icon/application-x-executable")
})
