defmodule LuxpkgsWeb.PageControllerTest do
  use LuxpkgsWeb.ConnCase

  test "GET /", %{conn: conn} do
    body = conn |> get(~p"/") |> html_response(200)
    assert body =~ "Luxpkgs"
    assert body =~ ~s(id="theme-dropdown")
    assert body =~ ~s(href="/javascript-required")
    assert body =~ "<noscript>"
    assert body =~ "body > :not(noscript)"
  end

  test "GET /javascript-required", %{conn: conn} do
    body = conn |> get(~p"/javascript-required") |> html_response(200)

    assert body =~ "Luxpkgs needs JavaScript"
    assert body =~ "Turn JavaScript on in your browser"
    assert body =~ ~s(href="https://lumen-oss.github.io")
    refute body =~ ~s(href="/packages")
  end
end
