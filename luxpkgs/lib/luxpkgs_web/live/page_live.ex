defmodule LuxpkgsWeb.PageLive do
  alias Luxpkgs.Packages
  alias Luxpkgs.Accounts
  use LuxpkgsWeb, :live_view

  import LuxpkgsWeb.PackageBox

  def mount(_params, _session, socket) do
    {:ok, {packages, meta}} = Packages.list_packages_paginated(%{page_size: 20})

    {:ok,
     socket
     |> assign(:packages, packages)
     |> assign(:total_count, meta.total_count)
     |> assign(:featured, featured_packages())
     |> assign(:active_users, Accounts.user_count())}
  end

  defp featured_packages do
    case Packages.list_featured(4) do
      [] -> Packages.list_popular(4)
      packages -> packages
    end
  end
end
