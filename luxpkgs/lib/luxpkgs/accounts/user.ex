defmodule Luxpkgs.Accounts.User do
  alias Luxpkgs.Accounts.TotpSecret
  alias Luxpkgs.Repo
  alias Ueberauth.Auth
  use Ecto.Schema
  import Ecto.Changeset
  import Ecto.Query

  schema "users" do
    field :email, :string
    field :confirmed_at, :utc_datetime
    field :authenticated_at, :utc_datetime, virtual: true

    # Used to uniquely identify the user in the database
    field :provider, :string
    field :username, :string
    field :aka, :string
    field :avatar_url, :string
    field :avatar_source, :string
    field :bio, :string
    field :suspended_at, :utc_datetime
    field :suspension_reason, :string

    has_one :admin, Luxpkgs.Admin.Admin

    timestamps(type: :utc_datetime)
  end

  @trusted_avatar_hosts ~w(avatars.githubusercontent.com)

  # RFC 5321 aware email limits with practical caps
  # RFC max is 254
  @email_max_length 160
  # RFC 5321 4.5.3.1.1
  @email_local_max_length 64
  # RFC 5321 4.5.3.1.2
  @email_domain_max_length 253

  # OWASP-like strict pattern
  # Local part: starts alnum, then alnum + a safe whitelist of RFC specials.
  #   `.` is only allowed as a separator (no leading/trailing/consecutive dots).
  #   `+` supports plus-addressing but must be followed by an alnum (no
  #   trailing/doubled plus, no plus next to a dot). `'` supports o'brien@example.com.
  # Domain: DNS labels 1..63 chars, alnum start/end, hyphens inside only.
  #   Requires at least one dot and a 2..63 letter TLD.
  # Rejected by construction: whitespace, CR/LF (SMTP/header injection),
  #   NUL and other control chars, backslash, quotes, `<>`, `()`, `[]`,
  #   `:`, `;`, `,`, `|`, `$`, backtick, etc.
  @email_regex ~r/\A[A-Za-z0-9](?:[A-Za-z0-9_&*'-]|\+[A-Za-z0-9])*(?:\.[A-Za-z0-9_&*'-](?:[A-Za-z0-9_&*'-]|\+[A-Za-z0-9])*)*@(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}\z/

  def unique_username(%Luxpkgs.Accounts.User{} = user), do: user.username

  def bio_changeset(user, bio) do
    user
    |> Ecto.Changeset.change(%{bio: sanitize_bio(bio)})
    |> validate_length(:bio, max: 160)
  end

  def suspended?(%__MODULE__{suspended_at: nil}), do: false
  def suspended?(%__MODULE__{}), do: true

  def suspend_changeset(user, attrs) do
    user
    |> cast(attrs, [:suspension_reason])
    |> validate_required([:suspension_reason])
    |> put_change(:suspended_at, DateTime.utc_now(:second))
  end

  def unsuspend_changeset(user) do
    change(user, %{suspended_at: nil, suspension_reason: nil})
  end

  defp sanitize_bio(bio) when is_binary(bio) do
    bio |> strip_urls() |> String.trim()
  end

  defp sanitize_bio(bio), do: bio

  # FIXME: heuristic, not a parser; obfuscated links (e.g. "evil . com") still pass.
  def strip_urls(bio) when is_binary(bio) do
    String.replace(bio, ~r/(?:https?:\/\/|www\.)[^\s]+|\b[a-z0-9-]+(?:\.[a-z0-9-]+)+\S*/i, "")
  end

  def strip_urls(bio) when is_nil(bio), do: bio

  def oauth_changeset(user, %Auth{} = auth, opts \\ []) do
    attrs = %{
      provider: to_string(auth.provider),
      # TODO: Github does this for some reason. We must test if gitlab does this too
      username: auth.info.nickname,
      aka: auth.info.name,
      avatar_url: auth.info.image
    }

    user
    |> email_changeset(%{email: auth.info.email})
    |> cast(attrs, [:provider, :username, :aka, :avatar_url])
    |> validate_required([:username])
    |> unique_constraint([:provider, :username])
    |> validate_provider()
    |> validate_avatar_url(opts)

    # |> validate_aka()
  end

  def validate_provider(changeset) do
    changeset
    |> validate_required(:provider)
    |> validate_inclusion(:provider, ["github", "gitlab", "atproto"])
  end

  defp validate_aka(changeset) do
    changeset =
      changeset
      |> unique_constraint(:aka)
      |> validate_length(:aka, min: 1, max: 20)
      |> validate_format(:aka, ~r/^[a-zA-Z0-9_\-]+$/,
        message: "only allows letters, numbers and underscores"
      )

    username = get_field(changeset, :username)
    aka = get_field(changeset, :aka)

    if username_exists?(username) && is_nil(aka) do
      validate_required(changeset, [:aka])
    else
      changeset
    end
  end

  def validate_avatar_url(changeset, opts \\ []) do
    trusted_hosts = @trusted_avatar_hosts ++ Keyword.get(opts, :extra_hosts, [])

    case get_field(changeset, :avatar_url) do
      nil ->
        changeset

      url when is_binary(url) ->
        uri = URI.parse(url)

        if uri.scheme == "https" and uri.host in trusted_hosts do
          changeset
        else
          add_error(changeset, :avatar_url, "must come from a trusted provider")
        end
    end
  end

  defp username_exists?(username) do
    !is_nil(Luxpkgs.Accounts.get_user_by_username(username))
  end

  def email_changeset(user, attrs) do
    user
    |> cast(attrs, [:email])
    |> normalize_email()
    |> validate_email()
    |> unique_constraint(:email)
  end

  defp normalize_domain_case(email) do
    case String.split(email, "@", parts: 2) do
      [local, domain] -> local <> "@" <> String.downcase(domain)
      _ -> email
    end
  end

  # Trim, reject invalid UTF-8, fold compatibility chars, lowercase the domain only.
  # The email address local part is technically case-sensitive, we do not touch it.
  defp normalize_email(changeset) do
    update_change(changeset, :email, fn
      nil ->
        nil

      email when is_binary(email) ->
        if String.valid?(email) do
          email
          |> String.trim()
          |> String.normalize(:nfkc)
          |> normalize_domain_case()
        else
          # Invalid UTF-8 collapses to nil so `validate_required/2` reports it
          # as blank rather than letting a malformed binary reach the DB.
          nil
        end

      _other ->
        nil
    end)
  end

  defp validate_email(changeset) do
    changeset
    |> validate_required([:email])
    |> validate_format(:email, @email_regex, message: "must be a valid email address")
    |> validate_length(:email, max: @email_max_length)
    |> validate_email_parts()
  end

  defp validate_email_parts(changeset) do
    validate_change(changeset, :email, fn :email, email ->
      case String.split(email, "@", parts: 2) do
        [local, domain] ->
          []
          |> check_part_length(local, @email_local_max_length, "local part")
          # Subsumed by @email_max_length today; still enforced if that cap is raised.
          |> check_part_length(domain, @email_domain_max_length, "domain")

        _ ->
          []
      end
    end)
  end

  defp check_part_length(errors, value, max, label) do
    if byte_size(value) > max do
      [{:email, "#{label} must be at most #{max} characters"} | errors]
    else
      errors
    end
  end

  def has_totp?(%__MODULE__{} = user) do
    Repo.exists?(from t in TotpSecret, where: t.user_id == ^user.id)
  end
end
