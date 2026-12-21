defmodule LuxpkgsWeb.PackageLive.Index do
  alias Luxpkgs.Packages
  use LuxpkgsWeb, :live_view

  import LuxpkgsWeb.PackageBox

  def mount(_params, _session, socket) do
    {:ok, socket}
  end

  def handle_params(params, _url, socket) do
    # Convert simple params to Flop format
    flop_params = convert_to_flop_params(params)

    case Packages.list_packages_paginated(flop_params) do
      {:ok, {packages, meta}} ->
        {:noreply, assign_package_list(socket, packages, meta, params)}

      {:error, meta} ->
        {:noreply, assign_package_list(socket, [], meta, params)}
    end
  end

  def handle_event("update_filter", params, socket) do
    # Clean up empty values
    clean_params =
      params
      |> Enum.reject(fn {key, value} -> value == "" or String.starts_with?(key, "_") end)
      |> Map.new()

    {:noreply, push_patch(socket, to: ~p"/packages?#{clean_params}")}
  end

  defp assign_package_list(socket, packages, meta, params) do
    catalog_count = if packages == [], do: Packages.count_visible()

    socket
    |> assign(:packages, packages)
    |> assign(:meta, meta)
    |> assign(:params, params)
    |> assign(:filtered, filtered?(params))
    |> assign(:catalog_count, catalog_count)
  end

  defp filtered?(params) do
    value = params["search"]
    is_binary(value) and value != ""
  end

  defp available_package_count(0), do: "No packages have been published yet."
  defp available_package_count(1), do: "1 package is available."
  defp available_package_count(count), do: "#{count} packages are available."

  # Convert simple URL params to Flop format
  defp convert_to_flop_params(params) do
    flop_params = %{}

    # Handle filters
    flop_params =
      case build_filters(params) do
        [] -> flop_params
        filters -> Map.put(flop_params, :filters, filters)
      end

    # Handle sorting
    flop_params =
      case params["sort"] do
        "name" ->
          flop_params
          |> Map.put(:order_by, [:name])
          |> Map.put(:order_directions, [:asc])

        "downloads" ->
          flop_params
          |> Map.put(:order_by, [:downloads])
          |> Map.put(:order_directions, [:desc])

        _ ->
          flop_params
          |> Map.put(:order_by, [:inserted_at])
          |> Map.put(:order_directions, [:desc])
      end

    # Handle pagination
    flop_params =
      if page = params["page"] do
        Map.put(flop_params, :page, String.to_integer(page))
      else
        flop_params
      end

    flop_params
  end

  defp build_filters(params) do
    %{search: search, author: author} = parse_search_query(params["search"])

    search_filters =
      if search != "", do: [%{field: :search, op: :ilike, value: search}], else: []

    author_filters =
      if author, do: [%{field: :author, op: :==, value: author}], else: []

    search_filters ++ author_filters
  end

  defp parse_search_query(search) when is_binary(search) do
    {terms, author} =
      search
      |> String.split(~r/\s+/u, trim: true)
      |> Enum.reduce({[], nil}, fn token, {terms, author} ->
        case String.split(token, ":", parts: 2) do
          [key, value] when value != "" ->
            if String.downcase(key) == "author" do
              {terms, value}
            else
              {[token | terms], author}
            end

          _ ->
            {[token | terms], author}
        end
      end)

    %{search: terms |> Enum.reverse() |> Enum.join(" "), author: author}
  end

  defp parse_search_query(_search), do: %{search: "", author: nil}
end
