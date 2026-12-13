defmodule LuxpkgsWeb.Admin.SourceHighlighter do
  @moduledoc """
  Highlights release source files with Lumis.

  Falls back to escaped plain text when no parser is available, so the
  admin still reads the file instead of an error.
  """

  import Phoenix.HTML, only: [html_escape: 1, safe_to_string: 1]

  @doc """
  Returns highlighted HTML for a source file.

  Token classes come from Lumis and are coloured in app.css, so the pane
  follows the admin theme instead of a fixed palette.
  """
  def highlight(content, kind \\ :rockspec) when is_binary(content) do
    options = [formatter: {:html_linked, language: language(kind)}]

    case Lumis.highlight(content, options) do
      {:ok, html} -> Phoenix.HTML.raw(html)
      {:error, _reason} -> plain(content)
    end
  end

  defp language(:lux_toml), do: "toml"
  defp language(_kind), do: "lua"

  defp plain(content) do
    escaped = content |> html_escape() |> safe_to_string()
    Phoenix.HTML.raw(~s(<pre class="lumis"><code>#{escaped}</code></pre>))
  end
end
