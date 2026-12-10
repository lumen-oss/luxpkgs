defmodule LuxpkgsWeb.AdminComponentsTest do
  use ExUnit.Case, async: true

  alias LuxpkgsWeb.AdminComponents

  test "format_age accepts both timestamp types" do
    now = DateTime.utc_now()

    assert AdminComponents.format_age(DateTime.add(now, -120, :minute)) == "2h ago"

    assert AdminComponents.format_age(DateTime.to_naive(DateTime.add(now, -120, :minute))) ==
             "2h ago"

    assert AdminComponents.format_age(nil) == "unknown"
  end

  test "format_datetime renders the audit timestamp format" do
    assert AdminComponents.format_datetime(~N[2026-12-10 20:14:26]) ==
             "Dec 10, 2026 at 20:14:26 UTC"

    assert AdminComponents.format_datetime(nil) == "-"
  end

  test "clean_params drops blanks and form defaults" do
    defaults = %{"q" => "", "status" => "all"}

    assert AdminComponents.clean_params(%{"q" => "", "status" => "all", "page" => "2"}, defaults) ==
             %{}

    assert AdminComponents.clean_params(%{"q" => "lua", "status" => "all"}, defaults) == %{
             "q" => "lua"
           }
  end
end
