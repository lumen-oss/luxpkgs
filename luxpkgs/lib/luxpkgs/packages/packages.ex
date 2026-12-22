defmodule Luxpkgs.Packages do
  @moduledoc """
  The Packages context.
  """

  import Ecto.Query, warn: false
  alias Ecto.Multi
  alias Luxpkgs.Accounts.User
  alias Luxpkgs.Admin.Admin
  alias Luxpkgs.Admin.Permissions
  alias Luxpkgs.Audit
  alias Luxpkgs.Manifests
  alias Luxpkgs.Repo

  alias Luxpkgs.Packages.DependencyGraph
  alias Luxpkgs.Packages.Label
  alias Luxpkgs.Packages.Labels
  alias Luxpkgs.Packages.Package
  alias Luxpkgs.Accounts.Scope

  require Logger

  @doc """
  Subscribes to scoped notifications about any package changes.

  The broadcasted messages match the pattern:

    * {:created, %Package{}}
    * {:updated, %Package{}}

  """
  def subscribe_packages(%Scope{} = scope) do
    key = scope.user.id

    Phoenix.PubSub.subscribe(Luxpkgs.PubSub, "user:#{key}:packages")
  end

  defp broadcast(%Scope{} = scope, message) do
    key = scope.user.id

    Phoenix.PubSub.broadcast(Luxpkgs.PubSub, "user:#{key}:packages", message)
  end

  @doc """
  Restricts a package query to public, active packages.
  """
  def visible(query \\ Package) do
    where(query, [p], p.status == :active)
  end

  def count_visible do
    Package
    |> visible()
    |> Repo.aggregate(:count, :id)
  end

  # We show at max 2 columns with 2 rows each. That's a sensible default. Modify later if needed.
  @max_related_packages 4

  @doc """
  Returns visible active packages related to a package by shared label kind.
  """
  def related_packages(%Package{} = package) do
    ecosystem = related_packages_by_kind(package, :ecosystem, [])
    similar = related_packages_by_kind(package, :generic, Enum.map(ecosystem, & &1.id))
    %{ecosystem: ecosystem, similar: similar}
  end

  defp related_packages_by_kind(%Package{id: package_id}, kind, excluded_ids) do
    label_ids =
      Repo.all(
        from l in Label,
          join: pl in "package_labels",
          on: pl.label_id == l.id,
          where: pl.package_id == ^package_id and l.kind == ^kind,
          select: l.id
      )

    if label_ids == [] do
      []
    else
      ranked_ids =
        Package
        |> visible()
        |> where([p], p.id != ^package_id)
        |> exclude_ids(excluded_ids)
        |> join(:inner, [p], pl in "package_labels", on: pl.package_id == p.id)
        |> where([_p, pl], pl.label_id in ^label_ids)
        |> group_by([p], [p.id, p.name])
        |> order_by([p, pl], desc: count(pl.label_id), asc: p.name)
        |> limit(@max_related_packages)
        |> select([p], p.id)
        |> Repo.all()

      packages_by_id =
        Package
        |> where([p], p.id in ^ranked_ids)
        |> preload(labels: ^from(l in Label, where: l.id in ^label_ids))
        |> Repo.all()
        |> Map.new(&{&1.id, &1})

      Enum.flat_map(ranked_ids, fn id ->
        case packages_by_id[id] do
          nil -> []
          package -> [package]
        end
      end)
    end
  end

  defp exclude_ids(query, []), do: query

  defp exclude_ids(query, ids) do
    where(query, [p], p.id not in ^ids)
  end

  @doc """
  Returns a paginated list of packages using Flop.

  Pass `include_hidden: true` to include hidden packages, for example when an
  owner is viewing their own profile.
  """
  def list_packages_paginated(flop_params \\ %{}, opts \\ []) do
    query = if Keyword.get(opts, :include_hidden, false), do: Package, else: visible()
    {author, labels, flop_params} = pop_package_filters(flop_params)
    query = query |> filter_by_author(author) |> filter_by_labels(labels)

    if Map.get(flop_params, :order_by) == [:downloads] do
      list_packages_by_downloads(query, flop_params)
    else
      case query
           |> preload([:releases, :user, :labels])
           |> Flop.validate_and_run(flop_params, for: Package) do
        {:ok, {packages, meta}} ->
          sorted_packages = Enum.map(packages, &sort_releases/1)
          {:ok, {sorted_packages, meta}}

        error ->
          error
      end
    end
  end

  defp list_packages_by_downloads(query, flop_params) do
    pagination_params = Map.merge(flop_params, %{order_by: [:name], order_directions: [:asc]})

    case Flop.validate_and_run(query, pagination_params, for: Package) do
      {:ok, {_packages, meta}} ->
        page = meta.current_page || 1
        page_size = meta.page_size || 10

        packages =
          query
          |> apply_download_filters(meta.flop.filters)
          |> join(:left, [p], r in Luxpkgs.Packages.Release, on: r.package_id == p.id)
          |> group_by([p], p.id)
          |> order_by([p, r],
            desc: fragment("COALESCE(SUM(?), 0)", r.download_count),
            asc: p.name
          )
          |> limit(^page_size)
          |> offset(^((page - 1) * page_size))
          |> preload([:releases, :user, :labels])
          |> Repo.all()
          |> Enum.map(&sort_releases/1)

        {:ok, {packages, meta}}

      error ->
        error
    end
  end

  defp pop_package_filters(flop_params) do
    filters = Map.get(flop_params, :filters) || []

    {special_filters, remaining_filters} =
      Enum.split_with(filters, &(Map.get(&1, :field) in [:author, :label]))

    author =
      Enum.find_value(special_filters, fn filter ->
        if Map.get(filter, :field) == :author, do: Map.get(filter, :value)
      end)

    labels =
      special_filters
      |> Enum.filter(&(Map.get(&1, :field) == :label))
      |> Enum.flat_map(&List.wrap(Map.get(&1, :value)))
      |> Enum.filter(&is_binary/1)
      |> Enum.uniq()

    flop_params =
      cond do
        special_filters == [] -> flop_params
        remaining_filters == [] -> Map.delete(flop_params, :filters)
        true -> Map.put(flop_params, :filters, remaining_filters)
      end

    {author, labels, flop_params}
  end

  defp filter_by_author(query, nil), do: query

  defp filter_by_author(query, author) when is_binary(author) do
    user_ids = from u in User, where: u.username == ^author, select: u.id
    where(query, [p], p.user_id in subquery(user_ids))
  end

  defp filter_by_labels(query, labels) do
    Enum.reduce(labels, query, &filter_by_label(&2, &1))
  end

  defp filter_by_label(query, slug) when is_binary(slug) do
    package_ids =
      from pl in "package_labels",
        join: l in Label,
        on: l.id == pl.label_id,
        where: l.slug == ^slug,
        select: pl.package_id

    where(query, [p], p.id in subquery(package_ids))
  end

  defp filter_by_label(query, _slug), do: query

  defp apply_download_filters(query, filters) do
    Enum.reduce(filters, query, fn
      %Flop.Filter{field: :user_id, op: :==, value: user_id}, query ->
        where(query, [p], p.user_id == ^user_id)

      %Flop.Filter{field: :search, op: :ilike, value: value}, query ->
        pattern = "%#{value}%"

        where(
          query,
          [p],
          ilike(p.name, ^pattern) or ilike(p.summary, ^pattern) or ilike(p.description, ^pattern)
        )

      _filter, query ->
        query
    end)
  end

  @doc """
  Returns the total download count across all packages published by the
  given user.
  """
  def total_downloads_by_user(%User{id: user_id}, opts \\ []) do
    Package
    |> join(:left, [p], r in Luxpkgs.Packages.Release, on: r.package_id == p.id)
    |> where([p], p.user_id == ^user_id)
    |> maybe_active_only(Keyword.get(opts, :include_hidden, false))
    |> select([_p, r], coalesce(sum(r.download_count), 0))
    |> Repo.one()
  end

  defp maybe_active_only(query, true), do: query
  defp maybe_active_only(query, false), do: visible(query)

  @doc """
  Returns package and download totals for a user, including hidden and removed packages.
  """
  def owner_stats(%User{id: user_id}) do
    Package
    |> join(:left, [p], r in Luxpkgs.Packages.Release, on: r.package_id == p.id)
    |> where([p], p.user_id == ^user_id)
    |> select([p, r], %{
      package_count: count(p.id, :distinct),
      download_count: coalesce(sum(r.download_count), 0)
    })
    |> Repo.one()
  end

  @doc """
  Returns all packages owned by a user, including hidden and removed packages.
  """
  def list_packages_by_user(%User{id: user_id}) do
    Package
    |> where([p], p.user_id == ^user_id)
    |> order_by([p], desc: p.updated_at, desc: p.id)
    |> preload(:releases)
    |> Repo.all()
    |> Enum.map(&sort_releases/1)
  end

  @doc """
  Returns a paginated package list for the admin area, including hidden
  packages. Supports a text search over package name, summary and owner
  username, plus status and featured filters.
  """
  def list_packages_admin(opts \\ []) do
    page_size = 20
    page = max(Keyword.get(opts, :page, 1), 1)
    search = opts |> Keyword.get(:search, "") |> to_string() |> String.trim()

    query =
      Package
      |> join(:inner, [p], u in User, on: u.id == p.user_id)
      |> filter_admin_status(Keyword.get(opts, :status, "all"))
      |> filter_admin_featured(Keyword.get(opts, :featured, "all"))
      |> filter_admin_search(search)

    total_count = Repo.aggregate(query, :count, :id)

    packages =
      query
      |> order_by([p], desc: p.updated_at)
      |> limit(^page_size)
      |> offset(^((page - 1) * page_size))
      |> preload([:user, :releases])
      |> Repo.all()
      |> Enum.map(&sort_releases/1)

    %{
      packages: packages,
      total_count: total_count,
      page: page,
      page_size: page_size,
      total_pages: max(ceil(total_count / page_size), 1)
    }
  end

  @doc """
  Returns aggregate counters for the admin dashboard.
  """
  def admin_stats do
    package_stats =
      Repo.one(
        from p in Package,
          select: %{
            packages: count(p.id),
            active_packages: filter(count(p.id), p.status == :active),
            hidden_packages: filter(count(p.id), p.status == :hidden),
            featured_packages: filter(count(p.id), not is_nil(p.featured_at))
          }
      )

    release_stats =
      Repo.one(
        from r in Luxpkgs.Packages.Release,
          select: %{
            releases: count(r.id),
            yanked_releases: filter(count(r.id), not is_nil(r.yanked_at)),
            downloads: coalesce(sum(r.download_count), 0)
          }
      )

    Map.merge(package_stats, release_stats)
  end

  defp filter_admin_search(query, ""), do: query

  defp filter_admin_search(query, search) do
    pattern = "%#{search}%"

    where(
      query,
      [p, u],
      ilike(p.name, ^pattern) or ilike(p.summary, ^pattern) or ilike(u.username, ^pattern)
    )
  end

  defp filter_admin_status(query, "active"), do: where(query, [p], p.status == :active)
  defp filter_admin_status(query, "hidden"), do: where(query, [p], p.status == :hidden)
  defp filter_admin_status(query, "removed"), do: where(query, [p], p.status == :removed)
  defp filter_admin_status(query, "all"), do: query

  defp filter_admin_featured(query, "true"), do: where(query, [p], not is_nil(p.featured_at))
  defp filter_admin_featured(query, "false"), do: where(query, [p], is_nil(p.featured_at))
  defp filter_admin_featured(query, "all"), do: query

  @doc """
  Returns curated featured packages ordered by most recently featured.
  """
  def list_featured(limit \\ 4) do
    Package
    |> visible()
    |> where([p], not is_nil(p.featured_at))
    |> order_by([p], desc: p.featured_at, desc: p.id)
    |> limit(^limit)
    |> preload(:releases)
    |> Repo.all()
    |> Enum.map(&sort_releases/1)
  end

  @doc """
  Returns the most popular packages ordered by total downloads.

  Used on the home page when no packages are curated.
  """
  def list_popular(limit \\ 4) do
    Package
    |> visible()
    |> join(:left, [p], r in Luxpkgs.Packages.Release, on: r.package_id == p.id)
    |> group_by([p], p.id)
    |> order_by([p, r], desc: fragment("COALESCE(SUM(?), 0)", r.download_count))
    |> limit(^limit)
    |> preload(:releases)
    |> Repo.all()
    |> Enum.map(&sort_releases/1)
  end

  @doc """
  Returns the most recently uploaded active packages.
  """
  def list_recent(limit \\ 5) do
    Package
    |> visible()
    |> order_by([p], desc: p.inserted_at, desc: p.id)
    |> limit(^limit)
    |> preload(:releases)
    |> Repo.all()
    |> Enum.map(&sort_releases/1)
  end

  @doc """
  Returns the list of packages with a given search query.
  Results are cached for 5 minutes to avoid repeated expensive queries.
  """
  def list_packages(:exact, query, opts) when is_binary(query) do
    page = Keyword.get(opts, :page, 1)
    page_size = Keyword.get(opts, :page_size, 20) |> min(50)
    cache_key = "search:#{String.downcase(query)}"

    case Cachex.fetch(:search_cache, cache_key, fn _key ->
           results =
             Package
             |> visible()
             |> where([p], ilike(p.name, ^"%#{query}%"))
             |> preload(:releases)
             |> Repo.all()
             |> Enum.map(&sort_releases/1)

           {:commit, results, ttl: :timer.minutes(5)}
         end) do
      {:ok, results} ->
        paginate(results, page, page_size)

      {:commit, results, _opts} ->
        paginate(results, page, page_size)

      {:commit, results} ->
        paginate(results, page, page_size)

      _ ->
        paginate([], page, page_size)
    end
  end

  def list_packages(:fuzzy, _query, _opts) do
    raise "Not yet implemented"
  end

  defp paginate(results, page, page_size) do
    offset = (page - 1) * page_size
    page_results = results |> Enum.drop(offset) |> Enum.take(page_size)

    %{
      packages: page_results,
      total_count: length(results),
      page: page,
      page_size: page_size,
      total_pages: ceil(length(results) / page_size)
    }
  end

  @doc """
  Gets a single package.

  Raises `Ecto.NoResultsError` if the Package does not exist.
  """
  def get_package!(name) do
    Package
    |> visible()
    |> Repo.get_by!(name: name)
    |> Repo.preload(:releases)
    |> sort_releases()
  end

  def get_package(name) do
    case Package |> visible() |> Repo.get_by(name: name) do
      nil ->
        nil

      package ->
        package
        |> Repo.preload(:releases)
        |> sort_releases()
    end
  end

  def get_package_any!(name) do
    Repo.get_by!(Package, name: name)
    |> Repo.preload(:releases)
    |> sort_releases()
  end

  def get_package_any(name) do
    case Repo.get_by(Package, name: name) do
      nil ->
        nil

      package ->
        package
        |> Repo.preload(:releases)
        |> sort_releases()
    end
  end

  @doc """
  Gets a single package.

  Raises `Ecto.NoResultsError` if the Package does not exist.
  """
  def get_package_by_id!(id) do
    Repo.get_by!(Package, id: id)
    |> Repo.preload(:releases)
    |> sort_releases()
  end

  def get_package_by_id(id) do
    case Repo.get_by(Package, id: id) do
      nil ->
        nil

      package ->
        package
        |> Repo.preload(:releases)
        |> sort_releases()
    end
  end

  @doc """
  Creates a package.
  """
  def create_package(
        %Scope{} = scope,
        %{"name" => _} = attrs
      ) do
    if has_permission?(scope, attrs) do
      changeset = Package.changeset(%Package{}, attrs, scope)

      Multi.new()
      |> Multi.insert(:package, changeset)
      |> Multi.insert(:audit, fn %{package: package} ->
        scope.user
        |> owner_audit(
          "package.created",
          "package",
          package.id,
          package.name,
          %{"status" => to_string(package.status)}
        )
        |> Audit.changeset()
      end)
      |> Repo.transaction()
      |> case do
        {:ok, %{package: package, audit: event}} ->
          package = Repo.preload(package, :releases)
          Audit.broadcast(event)
          DependencyGraph.invalidate()
          broadcast(scope, {:created, package})
          {:ok, package}

        {:error, :package, changeset, _changes} ->
          {:error, changeset}

        {:error, _step, reason, _changes} ->
          {:error, reason}
      end
    else
      {:error, :insufficient_permissions}
    end
  end

  def create_package(_, _) do
    {:error, :insufficient_permissions}
  end

  @doc """
  Updates a package.

  ## Examples

      iex> update_package(package, %{field: new_value})
      {:ok, %Package{}}

      iex> update_package(package, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_package(
        %Scope{} = scope,
        %Package{} = package,
        %{summary: _, description: _} = attrs
      ) do
    if has_permission?(scope, package) do
      changeset = Package.changeset(package, attrs, scope)

      changed =
        changeset.changes
        |> Map.keys()
        |> Enum.map(&to_string/1)
        |> Enum.sort()

      if changed == [] do
        {:ok, package}
      else
        metadata = %{"changed" => Enum.join(changed, ", ")}

        audit_attrs =
          owner_audit(
            scope.user,
            "package.updated",
            "package",
            package.id,
            package.name,
            metadata
          )

        Multi.new()
        |> Multi.update(:package, changeset)
        |> Multi.insert(:audit, Audit.changeset(audit_attrs))
        |> Repo.transaction()
        |> case do
          {:ok, %{package: package, audit: event}} ->
            Audit.broadcast(event)
            DependencyGraph.invalidate()
            broadcast(scope, {:updated, package})
            {:ok, package}

          {:error, :package, changeset, _changes} ->
            {:error, changeset}

          {:error, _step, reason, _changes} ->
            {:error, reason}
        end
      end
    else
      {:error, :insufficient_permissions}
    end
  end

  def update_package(_, _) do
    {:error, :insufficient_permissions}
  end

  @doc """
  Hides a package from public view. Moderators and admins can hide packages.
  """
  def hide_package(%Admin{} = admin, %Package{} = package, attrs \\ %{}) do
    set_package_status(admin, package, :hidden, "package.hidden", :hide_package, attrs)
  end

  @doc """
  Makes a hidden package public again.
  """
  def unhide_package(%Admin{} = admin, %Package{} = package) do
    set_package_status(admin, package, :active, "package.unhidden", :unhide_package, %{})
  end

  @doc """
  Removes an active or hidden package from public view.
  """
  def remove_package(%Admin{} = admin, %Package{} = package, attrs \\ %{}) do
    set_package_status(admin, package, :removed, "package.removed", :remove_package, attrs)
  end

  @doc """
  Restores a removed package to public view.
  """
  def restore_package(%Admin{} = admin, %Package{status: :removed} = package) do
    set_package_status(admin, package, :active, "package.restored", :restore_package, %{})
  end

  def restore_package(_admin, %Package{}), do: {:error, :invalid_transition}

  @doc """
  Hides a package whose stored source exceeds the size limit.

  Such a file should never have reached storage, so the package leaves
  public listings until an admin reviews it. Calling this again for an
  already hidden package does nothing.
  """
  def flag_oversized_source(%Package{status: :hidden} = package, _path), do: {:ok, package}

  def flag_oversized_source(%Package{} = package, path) do
    attrs = %{
      type: :system,
      action: "package.source_oversized",
      actor_label: "system",
      target_type: "package",
      target_id: package.id,
      target_label: package.name,
      metadata: %{"path" => path, "from" => to_string(package.status), "to" => "hidden"}
    }

    Multi.new()
    |> Multi.update(:package, Ecto.Changeset.change(package, status: :hidden))
    |> Multi.insert(:audit, Audit.changeset(attrs))
    |> Repo.transaction()
    |> case do
      {:ok, %{package: package, audit: event}} ->
        Audit.broadcast(event)
        Cachex.clear(:search_cache)
        DependencyGraph.invalidate()
        Manifests.rebuild()
        {:ok, package}

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  @doc """
  Marks a package as featured.
  """
  def feature_package(%Admin{} = admin, %Package{} = package) do
    set_package_featured(admin, package, true)
  end

  @doc """
  Removes the featured mark from a package.
  """
  def unfeature_package(%Admin{} = admin, %Package{} = package) do
    set_package_featured(admin, package, false)
  end

  @doc """
  Transfers a package left behind by a deleted account to an active user.
  """
  def transfer_package(%Admin{} = admin, %Package{} = package, %User{} = new_owner) do
    cond do
      not Permissions.can?(admin, :transfer_ownership) ->
        {:error, :insufficient_permissions}

      not deleted_owner?(package) ->
        {:error, :owner_active}

      new_owner.id == package.user_id or new_owner.provider == "deleted" ->
        {:error, :invalid_target}

      User.suspended?(new_owner) ->
        {:error, :suspended_target}

      true ->
        moderate_package(admin, package, "package.transferred", %{user_id: new_owner.id}, %{
          "from" => "deleted",
          "from_id" => package.user_id,
          "to" => new_owner.username || new_owner.email,
          "to_id" => new_owner.id
        })
    end
  end

  defp deleted_owner?(%Package{user_id: user_id}) do
    Repo.exists?(from u in User, where: u.id == ^user_id and u.provider == "deleted")
  end

  defp set_package_status(admin, package, status, action, permission, attrs) do
    if Permissions.can?(admin, permission) do
      if package.status == status do
        {:ok, package}
      else
        with {:ok, package} <-
               moderate_package(
                 admin,
                 package,
                 action,
                 put_moderation_note(%{status: status}, attrs),
                 %{"from" => to_string(package.status), "to" => to_string(status)}
               ) do
          Manifests.rebuild()
          {:ok, package}
        end
      end
    else
      {:error, :insufficient_permissions}
    end
  end

  defp set_package_featured(admin, package, featured?) do
    if Permissions.can?(admin, :feature_package) do
      if package.featured_at != nil == featured? do
        {:ok, package}
      else
        featured_at =
          if featured?, do: DateTime.utc_now() |> DateTime.truncate(:second)

        action = if featured?, do: "package.featured", else: "package.unfeatured"

        moderate_package(admin, package, action, %{featured_at: featured_at}, %{
          "featured" => featured?
        })
      end
    else
      {:error, :insufficient_permissions}
    end
  end

  defp put_moderation_note(changes, %{"moderation_note" => note}) when is_binary(note) do
    Map.put(changes, :moderation_note, note)
  end

  defp put_moderation_note(changes, _attrs), do: changes

  defp moderate_package(%Admin{} = admin, %Package{} = package, action, changes, metadata) do
    admin = Repo.preload(admin, :user)

    attrs = %{
      type: :package,
      action: action,
      actor_admin_id: admin.id,
      actor_label: admin.user.username || admin.user.email,
      target_type: "package",
      target_id: package.id,
      target_label: package.name,
      metadata: metadata
    }

    Multi.new()
    |> Multi.update(:package, Ecto.Changeset.change(package, changes))
    |> Multi.insert(:audit, Audit.changeset(attrs))
    |> Repo.transaction()
    |> case do
      {:ok, %{package: package, audit: event}} ->
        Audit.broadcast(event)
        Cachex.clear(:search_cache)
        DependencyGraph.invalidate()
        broadcast(Scope.for_package(package), {:updated, package})
        {:ok, package}

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  defp owner_audit(%User{} = user, action, target_type, target_id, target_label, metadata) do
    %{
      type: :package,
      action: action,
      actor_label: user.username || user.email,
      target_type: target_type,
      target_id: target_id,
      target_label: target_label,
      metadata: metadata
    }
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking package changes.

  ## Examples

      iex> change_package(package)
      %Ecto.Changeset{data: %Package{}}

  """
  def change_package(
        %Scope{} = scope,
        %Package{} = package,
        attrs
      ) do
    if has_permission?(scope, package) do
      Package.changeset(package, attrs, scope)
    else
      Package.changeset(package, attrs, scope)
      |> Ecto.Changeset.add_error(:name, "insufficient permissions to change package")
    end
  end

  def change_package(_, _, _) do
    {:error, :insufficient_permissions}
  end

  alias Luxpkgs.Packages.Release

  @doc """
  Subscribes to scoped notifications about any release changes.

  The broadcasted messages match the pattern:

    * {:created, %Release{}}
    * {:updated, %Release{}}
    * {:deleted, %Release{}}

  """
  def subscribe_releases(%Scope{} = scope) do
    key = scope.user.id

    Phoenix.PubSub.subscribe(Luxpkgs.PubSub, "user:#{key}:releases")
  end

  @doc """
  Returns the list of releases.

  ## Examples

      iex> list_releases(scope)
      [%Release{}, ...]

  """
  def list_releases(%Package{} = package) do
    Repo.get(Package, package.id)
    |> Repo.preload(:releases)
    |> sort_releases()
    |> Map.get(:releases)
  end

  @doc """
  Returns the highest release that is not yanked, or nil.
  """
  def latest_release(%Package{releases: releases}) when is_list(releases) do
    releases
    |> Enum.reject(& &1.yanked_at)
    |> Enum.sort(fn a, b -> Version.compare(a.version, b.version) != :gt end)
    |> List.last()
  end

  @doc """
  Replaces a package's stored labels with the labels from its latest non-yanked release.
  """
  def sync_package_labels(%Package{id: package_id}), do: sync_package_labels(package_id)

  def sync_package_labels(package_id) when is_integer(package_id) do
    Repo.transaction(fn ->
      entries = Labels.normalize(latest_active_release_metadata(package_id))
      replace_package_labels(package_id, entries)
    end)
  end

  defp latest_active_release_metadata(package_id) do
    releases =
      Repo.all(
        from r in Release,
          where: r.package_id == ^package_id and is_nil(r.yanked_at),
          select: %{version: type(r.version, :string), metadata: r.metadata}
      )

    case releases |> Enum.sort(&release_before_or_equal?/2) |> List.last() do
      nil -> nil
      release -> label_metadata(release.metadata)
    end
  end

  defp release_before_or_equal?(left, right) do
    case {Version.parse(left.version), Version.parse(right.version)} do
      {{:ok, left_version}, {:ok, right_version}} ->
        Version.compare(left_version, right_version) != :gt

      _ ->
        Luxpkgs.Packages.DependencyConstraint.compare_versions(left.version, right.version) != :gt
    end
  end

  defp label_metadata(metadata) when is_map(metadata) do
    Map.get(metadata, "labels") || Map.get(metadata, :labels)
  end

  defp label_metadata(_), do: nil

  defp replace_package_labels(package_id, entries) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    if entries != [] do
      rows =
        Enum.map(entries, fn entry ->
          Map.merge(entry, %{inserted_at: now, updated_at: now})
        end)

      Repo.insert_all(Label, rows,
        on_conflict: {:replace, [:name, :kind, :updated_at]},
        conflict_target: :slug
      )
    end

    slugs = Enum.map(entries, & &1.slug)

    labels =
      if slugs == [] do
        []
      else
        Repo.all(from l in Label, where: l.slug in ^slugs)
      end

    label_ids_by_slug = Map.new(labels, &{&1.slug, &1.id})

    Repo.delete_all(from pl in "package_labels", where: pl.package_id == ^package_id)

    package_label_rows =
      entries
      |> Enum.flat_map(fn entry ->
        case label_ids_by_slug[entry.slug] do
          nil ->
            []

          label_id ->
            [
              %{
                package_id: package_id,
                label_id: label_id,
                inserted_at: now,
                updated_at: now
              }
            ]
        end
      end)

    if package_label_rows != [] do
      Repo.insert_all("package_labels", package_label_rows)
    end

    labels
  end

  @doc """
  Returns the latest release version as a string, or nil.
  """
  def latest_version(%Package{} = package) do
    case latest_release(package) do
      nil -> nil
      release -> to_string(release.version)
    end
  end

  @doc """
  Returns the inserted_at date of the highest release that is not yanked, or nil
  """
  def latest_release_date(%Package{} = package) do
    case latest_release(package) do
      nil -> nil
      release -> release.inserted_at
    end
  end

  @doc """
  Gets a single release.

  Raises `Ecto.NoResultsError` if the Release does not exist.

  ## Examples

      iex> get_release!(123)
      %Release{}

      iex> get_release!(456)
      ** (Ecto.NoResultsError)

  """
  def get_release!(id) do
    Repo.get_by!(Release, id: id)
  end

  def get_release(id) do
    Repo.get_by(Release, id: id)
  end

  def get_public_release(id) do
    Release
    |> join(:inner, [r], p in Package, on: p.id == r.package_id)
    |> where([r, p], r.id == ^id and p.status == :active)
    |> Repo.one()
  end

  def get_public_release_by_rockspec_path(rockspec_path) when is_binary(rockspec_path) do
    Release
    |> join(:inner, [r], p in Package, on: p.id == r.package_id)
    |> where([r, p], r.rockspec_path == ^rockspec_path and p.status == :active)
    |> select([r], %{id: r.id, rockspec_path: r.rockspec_path})
    |> Repo.one()
  end

  def get_release_by_package_and_version(%Package{} = package, version) do
    Release
    |> where(package_id: ^package.id, version: ^version)
    |> Repo.one()
  end

  def yank_release(%Scope{} = scope, %Release{} = release),
    do: set_release_yanked(scope, release, true)

  @doc """
  Removes the yanked mark from a release.
  """
  def unyank_release(%Scope{} = scope, %Release{} = release),
    do: set_release_yanked(scope, release, false)

  defp set_release_yanked(%Scope{user: %User{} = user} = scope, %Release{} = release, yanked?) do
    release = Repo.preload(release, :package)
    package = release.package

    cond do
      package.user_id != user.id ->
        {:error, :insufficient_permissions}

      not Scope.package_permitted?(scope, package) ->
        {:error, :insufficient_permissions}

      release.yanked_at != nil == yanked? ->
        {:ok, release}

      true ->
        yanked_at =
          if yanked?, do: DateTime.utc_now() |> DateTime.truncate(:second)

        action = if yanked?, do: "release.yanked", else: "release.unyanked"

        attrs = %{
          type: :package,
          action: action,
          actor_label: user.username || user.email,
          target_type: "release",
          target_id: release.id,
          target_label: "#{package.name} #{release.version}",
          metadata: %{"package_id" => package.id, "version" => to_string(release.version)}
        }

        Multi.new()
        |> Multi.update(:release, Ecto.Changeset.change(release, yanked_at: yanked_at))
        |> Multi.run(:labels, fn _repo, %{release: release} ->
          sync_package_labels(release.package_id)
        end)
        |> Multi.insert(:audit, Audit.changeset(attrs))
        |> Repo.transaction()
        |> case do
          {:ok, %{release: release, audit: event}} ->
            Audit.broadcast(event)
            DependencyGraph.invalidate()
            Manifests.rebuild()
            broadcast(scope, {:updated, release})
            {:ok, release}

          {:error, _step, reason, _changes} ->
            {:error, reason}
        end
    end
  end

  @doc """
  Returns packages owned by the given user, matching by name (case-insensitive).
  """
  def get_package_by_user_and_name(%User{id: user_id}, name) when is_binary(name) do
    name_lower = String.downcase(name)

    Package
    |> visible()
    |> where([p], p.user_id == ^user_id and ilike(p.name, ^name_lower))
    |> preload(:releases)
    |> Repo.one()
    |> case do
      nil -> nil
      package -> sort_releases(package)
    end
  end

  @doc """
  Creates a release.
  """
  def add_release(
        %Scope{} = scope,
        %Package{} = package,
        %{
          "package" => package_name,
          "version" => version,
          "rockspec" => %Plug.Upload{} = rockspec
        } = attrs
      ) do
    if has_permission?(scope, package) do
      case Multi.new()
           |> Multi.insert(
             :release,
             package
             |> Ecto.build_assoc(:releases)
             |> Release.changeset(%{attrs | "rockspec" => File.read!(Path.expand(rockspec.path))})
           )
           |> Multi.run(:labels, fn _repo, %{release: release} ->
             sync_package_labels(release.package_id)
           end)
           |> Multi.run(:copy_rockspec, fn _repo, %{release: release} ->
             safe_package_name = Path.basename(package_name)
             safe_version = Path.basename(version)

             destination_path =
               Application.get_env(:luxpkgs, :rockspec_storage)
               |> Path.join("#{safe_package_name}-#{safe_version}.rockspec")
               |> Path.expand()

             case File.cp(
                    Path.expand(rockspec.path),
                    destination_path
                  ) do
               :ok ->
                 {:ok, release}

               {:error, reason} ->
                 {:error, reason}
             end
           end)
           |> Multi.insert(:audit, fn %{release: release} ->
             scope.user
             |> owner_audit(
               "release.published",
               "release",
               release.id,
               "#{package.name} #{release.version}",
               %{
                 "package_id" => package.id,
                 "version" => to_string(release.version),
                 "rockspec_path" => release.rockspec_path
               }
             )
             |> Audit.changeset()
           end)
           |> Repo.transaction() do
        {:ok, %{release: release, audit: event}} ->
          Audit.broadcast(event)
          DependencyGraph.invalidate()
          Manifests.rebuild()
          broadcast(scope, {:created, release})
          {:ok, release}

        {:error, :copy_rockspec, reason, _changes} ->
          Logger.error("Failed to copy rockspec file: #{reason}")
          {:error, :file_copy_failed}

        {:error, _step, reason, _changes} ->
          Logger.error("Failed to create release: #{inspect(reason)}")
          {:error, reason}
      end
    else
      {:error, :insufficient_permissions}
    end
  end

  def add_release(_, _, _) do
    {:error, :insufficient_permissions}
  end

  def increment_release_download_count(%Release{id: id}),
    do: increment_release_download_count(id)

  def increment_release_download_count(id) when is_integer(id) do
    Release
    |> where([r], r.id == ^id)
    |> Repo.update_all(inc: [download_count: 1])
  end

  # Regular scopes are not allowed to modify or create packages
  defp has_permission?(
         %Scope{user: %User{}, write_restricted: false, package_whitelist: _} =
           scope,
         %{"name" => _} = attrs
       ) do
    Scope.package_permitted?(scope, attrs)
  end

  defp has_permission?(
         %Scope{user: %User{} = user, write_restricted: false, package_whitelist: _} =
           scope,
         %Package{} = package
       ) do
    package.user_id == user.id && Scope.package_permitted?(scope, package)
  end

  defp has_permission?(%Scope{user: %User{}}, %{"name" => _}), do: false
  defp has_permission?(%Scope{user: %User{}}, %Package{}), do: false

  defp has_permission?(%Scope{user: %User{}} = scope, %Release{} = release) do
    release_scope = Scope.for_release(release)

    release_scope == scope && Scope.package_permitted?(scope, release.package)
  end

  defp sort_releases(package = %Package{}) do
    update_in(package.releases, fn releases ->
      Enum.sort(releases, fn r1, r2 ->
        Version.compare(r1.version, r2.version) != :gt
      end)
    end)
  end
end
