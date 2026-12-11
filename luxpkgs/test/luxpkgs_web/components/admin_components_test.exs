defmodule LuxpkgsWeb.AdminComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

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

  test "empty_state explains the list and offers a way out" do
    html =
      render_component(&AdminComponents.empty_state/1,
        icon: :flag,
        title: "No reports yet.",
        hint: "Reports filed by users will show up here."
      )

    assert html =~ "No reports yet."
    assert html =~ "Reports filed by users will show up here."
    refute html =~ "Clear filters"

    html =
      render_component(&AdminComponents.empty_state/1,
        icon: :flag,
        title: "Nothing here",
        clear: "/admin/reports"
      )

    assert html =~ ~s(href="/admin/reports")
    assert html =~ "Clear filters"
  end

  test "active_filter_count ignores blanks and defaults" do
    defaults = %{search: "", status: "all", include_deleted: false}

    assert AdminComponents.active_filter_count(defaults, defaults) == 0

    assert AdminComponents.active_filter_count(
             %{search: "lua", status: "all", include_deleted: true},
             defaults
           ) == 2
  end

  test "relative_time pairs the age with the exact time" do
    html =
      render_component(&AdminComponents.relative_time/1,
        at: DateTime.add(DateTime.utc_now(), -2, :hour)
      )

    assert html =~ "2h ago"
    assert html =~ "title="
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
