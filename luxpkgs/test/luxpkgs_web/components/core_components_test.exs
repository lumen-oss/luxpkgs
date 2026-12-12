defmodule LuxpkgsWeb.CoreComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias LuxpkgsWeb.CoreComponents
  alias LuxpkgsWeb.Layouts

  test "renders a title before the first pipe" do
    html =
      render_component(&CoreComponents.flash/1,
        kind: :success,
        flash: %{"success" => "Package hidden|busted-25 is hidden from the index."}
      )

    assert html =~ "Package hidden"
    assert html =~ "busted-25 is hidden from the index."
    refute html =~ "|"
    refute html =~ "Done"
  end

  test "uses the kind default title for a plain message" do
    html =
      render_component(&CoreComponents.flash/1,
        kind: :success,
        flash: %{"success" => "busted-25 is hidden from the index."}
      )

    assert html =~ "Done"
    assert html =~ "busted-25 is hidden from the index."
  end

  test "falls back to the default title for a leading pipe" do
    html =
      render_component(&CoreComponents.flash/1,
        kind: :success,
        flash: %{"success" => "|busted-25 is hidden from the index."}
      )

    assert html =~ "Done"
    refute html =~ "|"
    assert html =~ "busted-25 is hidden from the index."
  end

  test "splits only the first pipe" do
    html =
      render_component(&CoreComponents.flash/1,
        kind: :success,
        flash: %{"success" => "Package hidden|busted-25 | beta"}
      )

    assert html =~ "Package hidden"
    assert html =~ "busted-25 | beta"
  end

  test "error uses an assertive role and the other kinds use status" do
    error = render_component(&CoreComponents.flash/1, kind: :error, flash: %{"error" => "Boom."})
    assert error =~ ~s(role="alert")

    for kind <- [:info, :success, :warning] do
      html =
        render_component(&CoreComponents.flash/1,
          kind: kind,
          flash: %{Atom.to_string(kind) => "Hello."}
        )

      assert html =~ ~s(role="status")
    end
  end

  test "only info and success use the draining ring" do
    for kind <- [:info, :success] do
      html =
        render_component(&CoreComponents.flash/1,
          kind: kind,
          flash: %{Atom.to_string(kind) => "Hello."}
        )

      assert html =~ "flash-ring--drain"
    end

    for kind <- [:warning, :error] do
      html =
        render_component(&CoreComponents.flash/1,
          kind: kind,
          flash: %{Atom.to_string(kind) => "Hello."}
        )

      refute html =~ "flash-ring--drain"
    end
  end

  test "the auto-dismiss hook is only on info and success" do
    html =
      render_component(&Layouts.flash_group/1,
        flash: %{
          "info" => "Hello.",
          "success" => "Saved.",
          "warning" => "Careful.",
          "error" => "Boom."
        }
      )

    assert html =~ ~s(phx-hook="CountdownToast")
    assert length(String.split(html, "CountdownToast")) - 1 == 2
    refute html =~ ~s(data-flash-key="warning")
  end
end
