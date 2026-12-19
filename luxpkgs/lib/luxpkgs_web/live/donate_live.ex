defmodule LuxpkgsWeb.DonateLive do
  use LuxpkgsWeb, :live_view

  alias Luxpkgs.Accounts
  alias Luxpkgs.Packages

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:packages_count, Packages.count_visible())
     |> assign(:active_users, Accounts.user_count())}
  end
end
