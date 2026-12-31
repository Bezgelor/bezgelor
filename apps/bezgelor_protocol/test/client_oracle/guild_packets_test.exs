defmodule BezgelorProtocol.ClientOracle.GuildPacketsTest do
  @moduledoc """
  Every server message of the guild systems against the client's own parser:
  accepted whole, rejected when cut short.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.Guild
  alias BezgelorProtocol.Packets.World.Guild.Messages, as: G
  alias BezgelorProtocol.Packets.World.NetworkItem

  defp check(module, packet) do
    payload = ClientOracle.encode(module, packet)
    opcode = module.opcode()
    assert :ok = ClientOracle.accepts?(opcode, payload)

    assert {:error, _} =
             ClientOracle.accepts?(opcode, binary_part(payload, 0, byte_size(payload) - 1))
  end

  defp rank(name, permissions),
    do: %{name: name, permissions: permissions, bank_permissions: 0x1F, money_limit: 5000, repair_limit: 100}

  defp member(id, name, rank_index \\ 9) do
    %{
      identity: {1, id},
      rank: rank_index,
      name: name,
      sex: 1,
      class: 1,
      path: 2,
      level: 12,
      last_logout_days: 0.0,
      pvp: {1, 2, 3},
      note: "tank",
      recruitment: 0,
      plot: -1
    }
  end

  defp guild_data(overrides \\ %{}) do
    part = %{id: 4, ramps: [1, 2, 3]}

    Map.merge(
      %{
        id: 7,
        name: "Tank Commanders",
        flags: 1,
        type: 1,
        ranks: [rank("Leader", 0xFFFFFFFE), rank("Council", 0x1980), rank("Member", 0x800)],
        standard: %{background: part, foreground: part, scan_lines: part},
        member_count: 3,
        online_count: 2,
        influence: 1234,
        bonus_influence: 50,
        money: 99_999,
        war_coins: 0,
        bank_tab_count: 2,
        bank_tab_names: ["Mats", "Gear"],
        unlocked_perks: [36, 3, 31],
        active_perks: [{27, 0.5}],
        motd: "Welcome",
        info: "A guild",
        queue_state: 0,
        pvp: {1, 2, 3, 1500},
        created_days_ago: -3.5
      },
      overrides
    )
  end

  defp item(guid, tab, slot) do
    %{guid: guid, item_id: 123, location: 100 + tab, bag_index: slot, stack_count: 5, durability: 100}
  end

  describe "membership" do
    test "ServerGuildInit" do
      check(G.Init, %G.Init{
        nameplate_index: 1,
        guilds: [guild_data(), guild_data(%{id: 8, name: "Circle", type: 2, standard: nil})],
        selves: [member(1, "Tester", 0), member(1, "Tester", 9)],
        withdraw: [%{money: 5, tabs: [1, 2, 3], repair: 9}, nil]
      })

      check(G.Init, %G.Init{})
    end

    test "ServerGuildJoin",
      do:
        check(G.Join, %G.Join{
          guild: guild_data(),
          self: member(1, "Tester", 0),
          withdraw: %{money: 0, tabs: [], repair: 0},
          nameplate: true
        })

    test "ServerGuildRemove", do: check(G.Remove, %G.Remove{id: 7})

    test "ServerGuildRoster" do
      check(G.Roster, %G.Roster{id: 7, members: [member(1, "Tester", 0), member(2, "Robot")]})
      check(G.Roster, %G.Roster{id: 7, members: []})
    end

    test "ServerGuildMemberChange",
      do:
        check(G.MemberChange, %G.MemberChange{
          id: 7,
          member: member(2, "Robot"),
          member_count: 2,
          online_count: 1
        })

    test "ServerGuildMemberRemove",
      do:
        check(G.MemberRemove, %G.MemberRemove{id: 7, member: {1, 2}, member_count: 2, online_count: 1})

    test "ServerGuildRankChange" do
      check(G.RankChange, %G.RankChange{id: 7, ranks: [rank("Leader", 0xFFFFFFFE)]})
      check(G.RankChange, %G.RankChange{id: 7, ranks: []})
    end

    test "ServerGuildResult",
      do: check(G.Result, %G.Result{id: 7, reference_id: 2, target_name: "Robot", result: 42})

    test "ServerGuildInvite",
      do: check(G.Invite, %G.Invite{inviter: "Tester", guild_name: "Tank Commanders", flags: 2, type: 1})
  end

  describe "guild properties" do
    test "ServerGuildRename", do: check(G.Rename, %G.Rename{id: 7, name: "New Name"})
    test "ServerGuildMotdUpdate", do: check(G.Motd, %G.Motd{id: 7, text: "Raid at 8"})
    test "ServerGuildInfoMessageUpdate", do: check(G.InfoMessage, %G.InfoMessage{id: 7, text: "About us"})
    test "ServerGuildFlagsUpdate", do: check(G.Flags, %G.Flags{id: 7, flags: 3})

    test "ServerGuildStandard" do
      part = %{id: 4, ramps: [1, 2, 3]}

      check(G.Standard, %G.Standard{
        id: 7,
        standard: %{background: part, foreground: part, scan_lines: part}
      })
    end

    test "ServerGuildNameplateChange", do: check(G.NameplateChange, %G.NameplateChange{id: 7})

    test "ServerUnitGuildNameplateChanged",
      do: check(G.UnitNameplateChanged, %G.UnitNameplateChanged{unit_id: 12, name: "Tank Commanders", type: 1})

    test "ServerUnitMemberOfGuildChange" do
      check(G.UnitMemberOfGuildChange, %G.UnitMemberOfGuildChange{unit_id: 12, guild_ids: [7, 8]})
      check(G.UnitMemberOfGuildChange, %G.UnitMemberOfGuildChange{unit_id: 12, guild_ids: []})
    end

    test "ServerGuildInfluenceAndMoney",
      do:
        check(G.InfluenceAndMoney, %G.InfluenceAndMoney{
          id: 7,
          influence: 100,
          bonus_influence: 5,
          money: 1_000_000,
          war_coins: 0
        })

    test "ServerGuildClassification", do: check(G.Classification, %G.Classification{id: 7, classification: 4})
  end

  describe "perks" do
    test "ServerGuildPerkUnlocked", do: check(G.PerkUnlocked, %G.PerkUnlocked{id: 7, perk: 36})
    test "ServerGuildPerkActivated", do: check(G.PerkActivated, %G.PerkActivated{id: 7, perk: 27, days: 1.0})
    test "ServerGuildPerkDeactivated", do: check(G.PerkDeactivated, %G.PerkDeactivated{id: 7, perk: 27})
  end

  describe "logs" do
    defp entry(id, type),
      do: %{id: id, type: type, character_id: 1, item_id: 123, amount: 5, extra: 0, days_ago: 0.25}

    test "ServerGuildEventLog" do
      check(G.EventLog, %G.EventLog{id: 7, bank_log: false, entries: [entry(1, 3), entry(2, 5)]})
      check(G.EventLog, %G.EventLog{id: 7, bank_log: true, entries: [entry(1, 1000), entry(2, 100_000)]})
      check(G.EventLog, %G.EventLog{id: 7, entries: []})
    end

    test "ServerGuildEventLogChange", do: check(G.EventLogChange, %G.EventLogChange{id: 7, entry: entry(3, 4)})

    test "ServerGuildEventLogDeleteEntry",
      do: check(G.EventLogDeleteEntry, %G.EventLogDeleteEntry{id: 7, entry_id: 3})
  end

  describe "bank" do
    test "ServerGuildBankTabCount", do: check(G.BankTabCount, %G.BankTabCount{id: 7, count: 3})

    test "ServerGuildBankTabRename" do
      check(G.BankTabRename, %G.BankTabRename{id: 7, names: ["Mats", "Gear"]})
      check(G.BankTabRename, %G.BankTabRename{id: 7, names: []})
    end

    test "ServerGuildBankTabInventory" do
      check(G.BankTabInventory, %G.BankTabInventory{
        id: 7,
        tab: 100,
        items: [item(1, 0, 0), item(2, 0, 5)]
      })

      check(G.BankTabInventory, %G.BankTabInventory{id: 7, tab: 101, items: []})
    end

    test "ServerGuildBankTabInventory with a crafted, engraved item" do
      stored = %{
        item_id: 81_698,
        circuit: %{"props" => [34, 32, 33, 0, 0], "mults" => [1.0625, 1.0, 1.0], "core" => 82_657},
        runes: %{"slots" => [4, 2, 1, 6], "installed" => [78_240, 0, 0, 0]}
      }

      crafted = Map.merge(item(3, 0, 1), NetworkItem.state_fields(stored))
      assert crafted.core_item_id == 82_657
      assert length(crafted.microchips) == 5
      assert crafted.glyphs == [78_240, 0, 0, 0]

      check(G.BankTabInventory, %G.BankTabInventory{
        id: 7,
        tab: 100,
        items: [crafted, item(1, 0, 0)]
      })

      check(G.BankInventoryAdd, %G.BankInventoryAdd{id: 7, item: crafted})
    end

    test "ServerGuildBankInventoryAdd",
      do: check(G.BankInventoryAdd, %G.BankInventoryAdd{id: 7, item: item(1, 0, 3)})

    test "ServerGuildBankInventoryRemove",
      do: check(G.BankInventoryRemove, %G.BankInventoryRemove{id: 7, item_guid: 55})

    test "ServerGuildBankInventoryCount",
      do: check(G.BankInventoryCount, %G.BankInventoryCount{id: 7, item_guid: 55, count: 12})

    test "ServerGuildBankWithdraw",
      do: check(G.BankWithdraw, %G.BankWithdraw{id: 7, withdraw: %{money: 10, tabs: [1, 2], repair: 3}})
  end

  describe "PvP teams" do
    test "ServerGuildPvpStatsUpdate",
      do: check(G.PvpStatsUpdate, %G.PvpStatsUpdate{id: 7, wins: 1, losses: 2, draws: 3, rating: 1500})

    test "ServerGuildQueueStateChanged", do: check(G.QueueStateChanged, %G.QueueStateChanged{id: 7, state: 3})

    test "ServerWarPartyBossTokens" do
      check(G.WarPartyBossTokens, %G.WarPartyBossTokens{id: 7, tokens: [{100, 2}, {101, 1}]})
      check(G.WarPartyBossTokens, %G.WarPartyBossTokens{id: 7, tokens: []})
    end
  end

  describe "recruitment" do
    defp info,
      do: %{
        id: 7,
        name: "Tank Commanders",
        leader: "Tester",
        member_count: 3,
        perk_count: 2,
        classification: 1,
        recruiters: ["Tester", "Robot"]
      }

    test "ServerGuildRecruitmentAvailability",
      do: check(G.RecruitmentAvailability, %G.RecruitmentAvailability{id: 7, availability: 4})

    test "ServerRecruitmentGuildsList" do
      check(G.RecruitmentGuildsList, %G.RecruitmentGuildsList{guilds: [info(), %{info() | recruiters: []}]})
      check(G.RecruitmentGuildsList, %G.RecruitmentGuildsList{guilds: []})
    end

    test "ServerRecruitmentGuildsUpdate",
      do: check(G.RecruitmentGuildsUpdate, %G.RecruitmentGuildsUpdate{guilds: [info()]})

    test "ServerRecruitmentGuildDemands",
      do:
        check(G.RecruitmentGuildDemands, %G.RecruitmentGuildDemands{
          id: 7,
          demands: %{{1, :assault} => 3, {7, :support} => 1}
        })

    test "ServerRecruitmentGuildDescription",
      do: check(G.RecruitmentGuildDescription, %G.RecruitmentGuildDescription{id: 7, text: "Join us"})

    test "ServerRecruitmentGuildMinLevel",
      do: check(G.RecruitmentGuildMinLevel, %G.RecruitmentGuildMinLevel{id: 7, level: 20})

    test "ServerRecruitmentGuildDetails",
      do:
        check(G.RecruitmentGuildDetails, %G.RecruitmentGuildDetails{
          id: 7,
          description: "Join us",
          days_old: 12.5,
          taxes: true,
          min_level: 10,
          demands: %{{2, :assault} => 2}
        })

    test "ServerRecruitmentGuildsRecruiters" do
      check(G.RecruitmentGuildsRecruiters, %G.RecruitmentGuildsRecruiters{
        guilds: [
          %{id: 7, recruiting: true, recruiters: [{"Tester", true}, {"Robot", false}]},
          %{id: 8, recruiting: false, recruiters: []}
        ]
      })
    end
  end

  test "the perk bits are the 16 bytes least significant bit first" do
    assert Guild.perk_bits([1]) == <<1, 0::120>>
    assert Guild.perk_bits([9]) == <<0, 1, 0::112>>
    assert byte_size(Guild.perk_bits([36, 3, 31])) == 16
  end
end
