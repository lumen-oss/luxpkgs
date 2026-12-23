defmodule LuxpkgsWeb.PageLive do
  alias Luxpkgs.Packages
  alias Luxpkgs.Accounts
  use LuxpkgsWeb, :live_view

  import LuxpkgsWeb.PackageBox

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:most_downloaded, Packages.list_popular(5))
     |> assign(:new_packages, Packages.list_recent(5))
     |> assign(:featured, featured_packages())
     |> assign(:total_count, Packages.count_visible())
     |> assign(:active_users, Accounts.user_count())}
  end

  defp featured_packages do
    case Packages.list_featured(5) do
      [] -> Packages.list_popular(5)
      packages -> packages
    end
  end
end
