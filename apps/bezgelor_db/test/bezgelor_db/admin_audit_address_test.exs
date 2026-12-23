defmodule BezgelorDb.AdminAuditAddressTest do
  @moduledoc """
  An audit entry can hold the address the action came from: the column is `inet`, the callers and
  the Audit Log page use text. GitHub #2316.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Authorization, Repo}
  alias BezgelorDb.Schema.AdminAuditLog

  setup do
    %{admin: create_account("audit_address")}
  end

  test "an address is saved and read back as text", %{admin: admin} do
    for {given, read} <- [
          {"203.0.113.9", "203.0.113.9"},
          {"2001:DB8:0:0:0:0:0:1", "2001:db8::1"}
        ] do
      assert {:ok, entry} =
               Authorization.log_action(admin, "test.address", "account", admin.id, %{}, given)

      assert entry.ip_address == read
      assert Repo.get!(AdminAuditLog, entry.id).ip_address == read

      assert Enum.any?(
               Authorization.list_audit_log(),
               &(&1.id == entry.id and &1.ip_address == read)
             )
    end
  end

  test "an entry without an address stays without one", %{admin: admin} do
    assert {:ok, entry} = Authorization.log_action(admin, "test.address")
    assert Repo.get!(AdminAuditLog, entry.id).ip_address == nil
  end

  test "text that is no address is refused, not raised", %{admin: admin} do
    for bad <- ["not an address", "203.0.113", "203.0.113.9:6600"] do
      assert {:error, changeset} =
               Authorization.log_action(admin, "test.address", nil, nil, %{}, bad)

      assert Keyword.has_key?(changeset.errors, :ip_address)
    end
  end
end
