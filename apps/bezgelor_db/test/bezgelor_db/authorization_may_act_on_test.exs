defmodule BezgelorDb.Authorization.MayActOnTest do
  @moduledoc """
  `Authorization.may_act_on?/2`: a staff member may change an account only when they hold every
  staff permission it holds.
  """
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  alias BezgelorDb.Authorization

  @staff ["Moderator", "Game Master", "Senior GM", "Admin", "Super Admin"]
  # Every account is given Player when it is made.
  @not_staff ["Tester", "PTR Tester", "Bot User", "Bot Companions"]

  setup do
    Authorization.Sync.run()
    :ok
  end

  defp holding(names, opts \\ []) do
    account = create_account()
    for name <- List.wrap(names), do: give(account, Authorization.get_role_by_name(name), opts)
    account
  end

  defp give(account, role, opts \\ []),
    do: {:ok, _} = Authorization.assign_role(account, role, nil, opts)

  test "the built-in staff roles: who may act on whom" do
    may =
      for actor <- @staff,
          target <- @staff,
          Authorization.may_act_on?(holding(actor), holding(target)),
          do: {actor, target}

    assert may == [
             {"Moderator", "Moderator"},
             {"Game Master", "Game Master"},
             {"Senior GM", "Game Master"},
             {"Senior GM", "Senior GM"},
             {"Admin", "Moderator"},
             {"Admin", "Game Master"},
             {"Admin", "Senior GM"},
             {"Admin", "Admin"},
             {"Super Admin", "Moderator"},
             {"Super Admin", "Game Master"},
             {"Super Admin", "Senior GM"},
             {"Super Admin", "Admin"},
             {"Super Admin", "Super Admin"}
           ]
  end

  test "a role that is no staff power protects nobody" do
    moderator = holding("Moderator")
    for name <- @not_staff, do: assert(Authorization.may_act_on?(moderator, holding(name)), name)
    assert Authorization.may_act_on?(moderator, create_account())
  end

  test "all the roles of both accounts count together" do
    both = holding(["Moderator", "Senior GM"])

    refute Authorization.may_act_on?(holding("Moderator"), both)
    refute Authorization.may_act_on?(holding("Senior GM"), both)
    assert Authorization.may_act_on?(both, holding("Moderator"))
    assert Authorization.may_act_on?(both, holding("Senior GM"))
    assert Authorization.may_act_on?(holding(["Moderator", "Senior GM"]), both)
  end

  test "one staff permission of a role made by hand is enough" do
    {:ok, role} =
      Authorization.create_role(%{name: "Maintenance #{System.unique_integer([:positive])}"})

    key = Authorization.get_permission_by_key("server.maintenance_mode")
    {:ok, role} = Authorization.set_role_permissions(role, [key.id])
    account = create_account()
    give(account, role)

    refute Authorization.may_act_on?(holding("Admin"), account)
    assert Authorization.may_act_on?(holding("Super Admin"), account)
  end

  test "an account may always act on itself" do
    account = holding("Super Admin", realm_id: BezgelorCore.Realm.id() + 1)
    assert Authorization.may_act_on?(account, account)
    assert Authorization.may_act_on?(account.id, account.id)
  end

  test "a role on another realm protects the account here, and gives no power here" do
    elsewhere = holding("Super Admin", realm_id: BezgelorCore.Realm.id() + 1)

    refute Authorization.may_act_on?(holding("Admin"), elsewhere)
    refute Authorization.may_act_on?(elsewhere, holding("Moderator"))
  end
end
