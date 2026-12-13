defmodule LuxpkgsWeb.Admin.SourceHighlighterTest do
  use ExUnit.Case, async: true

  alias LuxpkgsWeb.Admin.SourceHighlighter

  test "highlights a rockspec as lua" do
    html = SourceHighlighter.highlight("local x = 1\nprint(x)\n") |> Phoenix.HTML.safe_to_string()

    assert html =~ ~s(class="language-lua")
    assert html =~ ~s(data-line="1")
  end

  test "highlights lux.toml as toml" do
    html =
      SourceHighlighter.highlight("[package]\nname = \"lux\"\n", :lux_toml)
      |> Phoenix.HTML.safe_to_string()

    assert html =~ ~s(class="language-toml")
  end

  test "escapes markup in the source" do
    html =
      SourceHighlighter.highlight("local x = \"<script>alert(1)</script>\"")
      |> Phoenix.HTML.safe_to_string()

    refute html =~ "<script>"
    assert html =~ "&lt;script&gt;"
  end
end
