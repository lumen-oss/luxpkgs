defmodule Luxpkgs.Accounts.UserTest do
  use Luxpkgs.DataCase, async: true

  import Luxpkgs.AccountsFixtures
  alias Luxpkgs.Accounts.User

  defp email_changeset(email), do: User.email_changeset(%User{}, %{email: email})

  defp auth(email, image \\ "https://avatars.githubusercontent.com/u/1") do
    %Ueberauth.Auth{
      provider: "github",
      info: %Ueberauth.Auth.Info{
        nickname: "ntb",
        name: "NTBBloodbath",
        email: email,
        image: image
      }
    }
  end

  describe "email_changeset/2 format" do
    test "accepts valid addresses" do
      for email <- [
            "user@example.com",
            "user.name@example.co.uk",
            "user+tag@example.com",
            "user+tag+more@example.com",
            "u+1@example.io",
            "o'brien@example.com",
            "a@mail.example.com"
          ] do
        assert email_changeset(email).valid?, "#{email} should be valid"
      end
    end

    test "rejects invalid addresses" do
      for email <- [
            "user",
            "@example.com",
            "user@",
            "user@@x.com",
            "user name@example.com",
            "user\tname@example.com",
            "user\r\n@example.com",
            "user\0name@example.com",
            "\"quoted\"@example.com",
            "user@[192.168.1.1]",
            "user@example",
            "user@example.c",
            "user@example.123",
            ".user@example.com",
            "user.@example.com",
            "user..name@example.com",
            "user@-example.com",
            "user@example-.com",
            "user+@example.com",
            "+user@example.com",
            "user+.tag@example.com",
            "user.+tag@example.com",
            "user++tag@example.com"
          ] do
        refute email_changeset(email).valid?, "#{inspect(email)} should be invalid"
      end
    end
  end

  describe "email_changeset/2 normalization" do
    test "trims and lowercases only the domain" do
      assert email_changeset(" User@Example.COM ").changes.email == "User@example.com"
    end

    test "folds compatibility characters" do
      assert email_changeset("ａ＠ｂ.com").changes.email == "a@b.com"
    end

    test "is idempotent" do
      once = email_changeset(" User@Example.COM ").changes.email
      assert email_changeset(once).changes.email == once
    end

    test "reports invalid UTF-8 as blank" do
      changeset = email_changeset(<<255, 254>>)
      refute changeset.valid?
      assert {"can't be blank", _} = changeset.errors[:email]
    end
  end

  describe "email_changeset/2 lengths" do
    test "accepts a 64-char local part and rejects 65" do
      assert email_changeset(String.duplicate("a", 64) <> "@example.com").valid?
      refute email_changeset(String.duplicate("a", 65) <> "@example.com").valid?
    end

    test "accepts 160 total characters and rejects 161" do
      local = String.duplicate("a", 64)
      domain_160 = String.duplicate("a", 63) <> "." <> String.duplicate("b", 31)
      assert byte_size(local <> "@" <> domain_160) == 160
      assert email_changeset(local <> "@" <> domain_160).valid?

      domain_161 = String.duplicate("a", 63) <> "." <> String.duplicate("b", 32)
      assert byte_size(local <> "@" <> domain_161) == 161
      refute email_changeset(local <> "@" <> domain_161).valid?
    end
  end

  describe "email_changeset/2 error messages" do
    test "format failures share one message" do
      for email <- [
            "user@",
            "@example.com",
            "user@@x.com",
            "user name@example.com",
            "user+@example.com"
          ] do
        assert {"must be a valid email address", _} = email_changeset(email).errors[:email]
      end
    end
  end

  describe "email_changeset/2 uniqueness" do
    test "surfaces the case-insensitive unique index as a changeset error" do
      user_fixture(%{email: "dup@example.com"})

      changeset =
        %User{}
        |> User.email_changeset(%{email: "DUP@example.com"})
        |> Ecto.Changeset.change(%{
          provider: "github",
          username: "dup_#{System.unique_integer([:positive])}"
        })

      assert {:error, changeset} = Repo.insert(changeset)
      assert {"has already been taken", _} = changeset.errors[:email]
    end
  end

  describe "oauth_changeset/2" do
    test "accepts a valid GitHub payload" do
      assert User.oauth_changeset(%User{}, auth("user@example.com")).valid?
    end

    test "requires an email" do
      changeset = User.oauth_changeset(%User{}, auth(nil))
      refute changeset.valid?
      assert {"can't be blank", _} = changeset.errors[:email]
    end

    test "rejects an avatar host outside the trusted list" do
      changeset =
        User.oauth_changeset(%User{}, auth("user@example.com", "https://evil.example/a.png"))

      refute changeset.valid?
      assert {"must come from a trusted provider", _} = changeset.errors[:avatar_url]
    end
  end
end
