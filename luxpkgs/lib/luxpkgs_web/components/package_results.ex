defmodule LuxpkgsWeb.PackageResults do
  use LuxpkgsWeb, :html

  alias Luxpkgs.Packages

  attr :id, :string, required: true
  attr :packages, :list, required: true
  attr :show_owner, :boolean, default: true
  attr :show_status, :boolean, default: false

  def package_results(assigns) do
    ~H"""
    <div class="results-layout" id={@id} phx-hook="PackagePreview">
      <section
        class={["package-list", !@show_owner && "package-list-no-owner"]}
        aria-label="Package results"
      >
        <div class="list-head" aria-hidden="true">
          <span>Package</span>
          <span :if={@show_owner}>Owner</span>
          <span>Updated</span>
          <span>Downloads</span>
        </div>

        <%= for {package, index} <- Enum.with_index(@packages) do %>
          <div class="package-item">
            <.link
              navigate={~p"/package/#{package.name}"}
              class={["package-row", index == 0 && "is-selected"]}
              data-package={package.name}
            >
              <span class="package-cell">
                <span class="package-name-row">
                  <span class="package-name">{package.name}</span>
                  <%= if @show_status do %>
                    <span :if={not is_nil(package.featured_at)} class="badge badge-primary badge-sm">
                      Featured
                    </span>
                    <span :if={package.status == :hidden} class="badge badge-warning badge-sm">
                      Hidden
                    </span>
                    <span :if={package.status == :removed} class="badge badge-error badge-sm">
                      Removed
                    </span>
                  <% end %>
                </span>
                <span class="package-summary">
                  {package.summary || "No description available"}
                </span>
                <span class="package-mobile-meta">
                  v{preview_version(package)} / {format_count(preview_downloads(package))} downloads
                </span>
              </span>
              <span :if={@show_owner} class="package-owner">{preview_owner(package)}</span>
              <span class="package-updated">{preview_date(package)}</span>
              <span class="package-downloads">
                {format_count(preview_downloads(package))}
              </span>
            </.link>
          </div>
        <% end %>
      </section>

      <aside class="preview-panel" aria-label="Package preview">
        <%= for {package, index} <- Enum.with_index(@packages) do %>
          <div
            class={["package-preview", index == 0 && "is-selected"]}
            data-package={package.name}
            hidden={index != 0}
          >
            <div class="preview-head">
              <h2>{package.name}</h2>
              <span :if={@show_owner} class="preview-owner">{preview_owner(package)}</span>
            </div>
            <p class="preview-summary">
              {package.summary || "No description available"}
            </p>

            <.command_block
              id={"install-command-#{package.name}"}
              label="Install to project with Lux"
              command={"lx add #{package.name}"}
            />

            <dl class="preview-meta">
              <div>
                <dt>Version</dt>
                <dd>{preview_version(package)}</dd>
              </div>
              <div>
                <dt>Releases</dt>
                <dd>{length(package.releases)}</dd>
              </div>
              <div>
                <dt>License</dt>
                <dd>{preview_license(package)}</dd>
              </div>
              <div>
                <dt>Required Lua</dt>
                <dd>{preview_lua(package)}</dd>
              </div>
              <div>
                <dt>Updated</dt>
                <dd>{preview_date(package)}</dd>
              </div>
              <div>
                <dt>Downloads</dt>
                <dd>{format_count(preview_downloads(package))}</dd>
              </div>
              <div class="labels-cell">
                <dt>Labels</dt>
                <dd>
                  <%= if preview_labels(package) == [] do %>
                    <span class="preview-hint">No labels</span>
                  <% else %>
                    <span class="tag-row">
                      <span
                        :for={label <- preview_labels(package)}
                        class={[
                          "badge badge-soft badge-sm",
                          label.kind == :ecosystem && "ecosystem-label"
                        ]}
                      >
                        {label.name}
                      </span>
                    </span>
                  <% end %>
                </dd>
              </div>
            </dl>

            <.link navigate={~p"/package/#{package.name}"} class="primary-link">
              View package
            </.link>
            <p class="preview-hint">
              Hover or focus a row to preview.
            </p>
          </div>
        <% end %>
      </aside>
    </div>
    """
  end

  def preview_date(package) do
    case Packages.latest_release_date(package) || package.inserted_at do
      %DateTime{} = date -> Calendar.strftime(date, "%b %d, %Y")
      %NaiveDateTime{} = date -> Calendar.strftime(date, "%b %d, %Y")
      _ -> "-"
    end
  end

  def preview_downloads(package) do
    package.releases
    |> List.wrap()
    |> Enum.map(& &1.download_count)
    |> Enum.sum()
  end

  defp preview_owner(%{user: %{username: username}}) when is_binary(username), do: username
  defp preview_owner(_package), do: "unknown"

  defp preview_metadata(package) do
    case Packages.latest_release(package) do
      nil -> %{}
      release when is_map(release.metadata) -> release.metadata
      _ -> %{}
    end
  end

  defp preview_license(package) do
    metadata = preview_metadata(package)

    case metadata["license"] || metadata[:license] do
      value when is_binary(value) and value != "" -> value
      _ -> "-"
    end
  end

  defp preview_lua(package) do
    metadata = preview_metadata(package)

    case metadata["lua"] || metadata[:lua] do
      value when is_binary(value) and value != "" ->
        value

      _ ->
        dependencies = metadata["dependencies"] || metadata[:dependencies] || []

        Enum.find_value(List.wrap(dependencies), "-", fn
          dependency when is_binary(dependency) ->
            case String.trim(dependency) do
              "lua " <> constraint -> String.trim(constraint)
              _ -> nil
            end

          _ ->
            nil
        end)
    end
  end

  defp preview_version(package) do
    case Packages.latest_release(package) do
      nil -> "-"
      release -> to_string(release.version)
    end
  end

  defp preview_labels(package) do
    package.labels
    |> List.wrap()
    |> Enum.sort_by(&(&1.kind != :ecosystem))
  end
end
