defmodule LuxpkgsWeb.AdminComponents do
  @moduledoc """
  Helpers shared by the admin screens.
  """
  use Phoenix.Component

  import LuxpkgsWeb.CoreComponents, only: [icon: 1]

  attr :params, :map, required: true
  attr :page, :integer, required: true
  attr :total_pages, :integer, required: true
  attr :path, :string, required: true

  def admin_pagination(assigns) do
    ~H"""
    <div :if={@total_pages > 1} class="flex flex-wrap items-center justify-between gap-3">
      <span class="text-sm text-base-content/70">
        Page {@page} of {@total_pages}
      </span>
      <div class="join">
        <.link
          :if={@page > 1}
          patch={page_path(@path, @params, @page - 1)}
          class="btn btn-sm join-item"
        >
          <.icon name={:chevron_left} type={:outline} class="size-4" /> Previous
        </.link>
        <span :if={@page == 1} class="btn btn-sm join-item btn-disabled">
          <.icon name={:chevron_left} type={:outline} class="size-4" /> Previous
        </span>
        <.link
          :if={@page < @total_pages}
          patch={page_path(@path, @params, @page + 1)}
          class="btn btn-sm join-item"
        >
          Next <.icon name={:chevron_right} type={:outline} class="size-4" />
        </.link>
        <span :if={@page >= @total_pages} class="btn btn-sm join-item btn-disabled">
          Next <.icon name={:chevron_right} type={:outline} class="size-4" />
        </span>
      </div>
    </div>
    """
  end

  attr :icon, :atom, required: true
  attr :title, :string, required: true
  attr :hint, :string, default: nil
  attr :clear, :string, default: nil

  @doc """
  Explains an empty list, and offers a way out when filters caused it.
  """
  def empty_state(assigns) do
    ~H"""
    <div class="rounded-box border border-dashed border-base-300 bg-base-100 p-8 text-center">
      <div class="mx-auto flex size-12 items-center justify-center rounded-full bg-base-200 text-base-content/50">
        <.icon name={@icon} type={:outline} class="size-6" />
      </div>
      <h2 class="mt-3 text-lg font-semibold">{@title}</h2>
      <p :if={@hint} class="mt-1 text-sm text-base-content/70">{@hint}</p>
      <.link :if={@clear} patch={@clear} class="btn btn-sm mt-4">
        Clear filters
      </.link>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :count, :integer, required: true
  slot :inner_block, required: true

  @doc """
  Keeps the filter form collapsed on phones while the active count stays visible.
  """
  def filter_disclosure(assigns) do
    ~H"""
    <details id={@id} class="admin-filters" phx-hook="ResponsiveDetails">
      <summary class="mb-3 flex w-fit cursor-pointer list-none items-center gap-2 rounded-lg border border-base-300 bg-base-100 px-3 py-2 text-sm font-medium md:hidden [&::-webkit-details-marker]:hidden">
        <.icon name={:adjustments_horizontal} type={:outline} class="size-4" /> Filters
        <span :if={@count > 0} class="badge badge-sm badge-primary">{@count}</span>
      </summary>
      {render_slot(@inner_block)}
    </details>
    """
  end

  @doc """
  Counts the filters that differ from the form defaults.
  """
  def active_filter_count(filters, defaults) do
    Enum.count(defaults, fn {key, default} ->
      Map.get(filters, key) not in [nil, "", default]
    end)
  end

  defp page_path(path, params, page) do
    path <> "?" <> URI.encode_query(Map.put(params, "page", page))
  end

  @doc """
  Drops blank values and the defaults of a filter form.
  """
  def clean_params(params, defaults) do
    params
    |> Map.take(Map.keys(defaults))
    |> Enum.reject(fn {key, value} -> value in [nil, ""] or value == defaults[key] end)
    |> Map.new()
  end

  attr :at, :any, required: true

  @doc """
  Shows how long ago something happened, with the exact time on hover.
  """
  def relative_time(assigns) do
    ~H"""
    <span :if={@at} title={format_date(@at)}>{format_age(@at)}</span>
    <span :if={!@at}>-</span>
    """
  end

  def parse_page(page) do
    case Integer.parse(to_string(page || "")) do
      {number, _rest} when number > 0 -> number
      _ -> 1
    end
  end

  @doc """
  Turns a status atom into the label shown next to a badge.
  """
  def status_label(status), do: status |> to_string() |> String.capitalize()

  def status_badge(:active), do: "badge badge-success badge-sm md:badge-md"
  def status_badge(:hidden), do: "badge badge-warning badge-sm md:badge-md"
  def status_badge(:removed), do: "badge badge-error badge-sm md:badge-md"
  def status_badge(:open), do: "badge badge-warning"
  def status_badge(:resolved), do: "badge badge-success"
  def status_badge(:dismissed), do: "badge badge-ghost"

  def format_date(nil), do: "-"
  def format_date(date), do: Calendar.strftime(date, "%Y-%m-%d - %H:%M %Z")

  def format_datetime(nil), do: "-"

  def format_datetime(datetime),
    do: Calendar.strftime(datetime, "%b %d, %Y at %H:%M:%S UTC")

  def format_age(nil), do: "unknown"

  def format_age(%DateTime{} = datetime) do
    age(DateTime.diff(DateTime.utc_now(), datetime, :second), datetime)
  end

  def format_age(%NaiveDateTime{} = datetime) do
    age(NaiveDateTime.diff(NaiveDateTime.utc_now(), datetime), datetime)
  end

  defp age(seconds, datetime) do
    seconds = max(seconds, 0)

    cond do
      seconds < 60 -> "just now"
      seconds < 3_600 -> "#{div(seconds, 60)}m ago"
      seconds < 86_400 -> "#{div(seconds, 3_600)}h ago"
      seconds < 604_800 -> "#{div(seconds, 86_400)}d ago"
      true -> Calendar.strftime(datetime, "%b %d")
    end
  end
end
