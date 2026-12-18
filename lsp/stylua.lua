return {
  cmd = { "stylua", "--lsp", "--search-parent-directories", "--respect-ignores" },
  root_markers = { "stylua.toml", ".stylua.toml" },
  filetypes = { "lua" },
}
