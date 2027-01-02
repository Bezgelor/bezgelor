defmodule BezgelorWorld.Guild.PermissionsTest do
  @moduledoc "Rank permission bits, bank bits, limits, guild types and text rules."
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorWorld.Guild.{Permissions, Result, Rules, Types}

  describe "permission bits (bit n is GuildPermission row n)" do
    test "match NexusForever's GuildRankPermission values" do
      assert Permissions.bit(:reserve_community_plot) == 0x2
      assert Permissions.bit(:create_and_remove_rank) == 0x4
      assert Permissions.bit(:edit_lower_rank_permissions) == 0x8
      assert Permissions.bit(:spend_influence) == 0x10
      assert Permissions.bit(:rename_rank) == 0x20
      assert Permissions.bit(:vote) == 0x40
      assert Permissions.bit(:change_member_rank) == 0x80
      assert Permissions.bit(:invite) == 0x100
      assert Permissions.bit(:kick) == 0x200
      assert Permissions.bit(:edit_holomark) == 0x400
      assert Permissions.bit(:member_chat) == 0x800
      assert Permissions.bit(:officer_chat) == 0x1000
      assert Permissions.bit(:bank_tab_rename) == 0x2000
      assert Permissions.bit(:remove_community_plot_reservation) == 0x4000
      assert Permissions.bit(:message_of_the_day) == 0x08000000
      assert Permissions.bit(:delete_community_decor) == 0x10000000
      assert Permissions.bit(:bank_tab_log) == 0x20000000
      assert Permissions.bit(:decorate_community) == 0x40000000
      assert Permissions.bit(:change_community_remodel_options) == 0x80000000
    end

    test "the named permissions are all rows of GuildPermission.tbl" do
      ids = MapSet.new(Permissions.table(), & &1.id)

      for name <- ~w(reserve_community_plot create_and_remove_rank edit_lower_rank_permissions spend_influence
                     rename_rank vote change_member_rank invite kick edit_holomark member_chat officer_chat
                     bank_tab_rename remove_community_plot_reservation message_of_the_day delete_community_decor
                     bank_tab_log decorate_community change_community_remodel_options)a do
        bit = Permissions.bit(name)
        assert MapSet.member?(ids, bit |> :math.log2() |> round()), "#{name} is not a table row"
      end

      lua = Map.new(Permissions.table(), &{&1.id, &1.lua_variable})
      assert lua[8] == "bInvite"
      assert lua[9] == "bKick"
      assert lua[27] == "bMessageOfTheDay"
      assert lua[29] == "bBankTabLog"
    end

    test "which permissions a guild type has" do
      guild = Permissions.allowed(1)
      circle = Permissions.allowed(2)
      war_party = Permissions.allowed(3)
      community = Permissions.allowed(7)

      assert Permissions.has?(guild, :officer_chat)
      refute Permissions.has?(circle, :officer_chat)
      assert Permissions.has?(circle, :invite)
      assert Permissions.has?(guild, :bank_tab_log)
      refute Permissions.has?(circle, :bank_tab_log)
      assert Permissions.has?(community, :decorate_community)
      refute Permissions.has?(guild, :decorate_community)
      assert Permissions.has?(war_party, :officer_chat)
      refute Permissions.has?(guild, :reserve_community_plot)
      assert Permissions.has?(community, :reserve_community_plot)
    end

    test "default masks: the leader everything, the council NexusForever's Council, the member chat" do
      assert Permissions.leader_mask(1) == Permissions.allowed(1)
      assert (Permissions.leader_mask(1) &&& 1) == 0

      assert Permissions.council_mask(1) ==
               (0x1000 ||| 0x800 ||| 0x200 ||| 0x100 ||| 0x80 ||| 0x40)

      # a circle's council has no officer chat
      assert Permissions.council_mask(2) == (0x800 ||| 0x200 ||| 0x100 ||| 0x80 ||| 0x40)
      assert Permissions.member_mask(1) == 0x800
    end

    test "clamp drops what the type lacks and bit 0" do
      assert Permissions.clamp(0xFFFFFFFF, 2) == Permissions.allowed(2)
      assert Permissions.clamp(0x1, 1) == 0
      assert Permissions.clamp(0x100, 1) == 0x100
    end

    test "names lists the permissions of a mask" do
      assert Permissions.names(0x900) == [:invite, :member_chat]
    end

    test "default ranks of a new guild" do
      assert [leader, council, member] = Permissions.default_ranks(1, "Boss", "Officer", "Grunt")
      assert {leader.index, council.index, member.index} == {0, 1, 9}
      assert {leader.name, council.name, member.name} == {"Boss", "Officer", "Grunt"}
      assert leader.money_withdrawal_limit == -1
      assert member.money_withdrawal_limit == 0
      assert member.bank_permissions == 0
    end
  end

  describe "bank bits" do
    test "six bits per tab, tab 0 lowest" do
      tab = %{visible: true, deposit: false, authenticator: false, limit_id: 5}
      bits = Permissions.put_tab(0, 2, %{visible: true, deposit: false, limit_id: 5})
      assert bits == (4 ||| 8) <<< 12
      assert Permissions.tab(bits, 2) == tab
      assert Permissions.tab(bits, 0) == %{visible: false, deposit: false, authenticator: false, limit_id: 1}
    end

    test "a tab's bits can be replaced without touching the others" do
      bits = Permissions.full_bank()
      changed = Permissions.put_tab(bits, 3, %{visible: false, deposit: false, limit_id: 1})
      assert Permissions.tab(changed, 3) == %{visible: false, deposit: false, authenticator: false, limit_id: 1}
      assert Permissions.tab(changed, 2) == Permissions.tab(bits, 2)
      assert Permissions.tab(changed, 4) == Permissions.tab(bits, 4)
    end

    test "full bank sees, deposits and withdraws without limit in every tab" do
      for i <- 0..9 do
        assert %{visible: true, deposit: true, limit_id: 8} = Permissions.tab(Permissions.full_bank(), i)
      end
    end

    test "the withdraw limits are the UI's: 0, 1, 2, 5, 10, 25, 50, unlimited" do
      assert Permissions.withdraw_limits() == [0, 1, 2, 5, 10, 25, 50, -1]
      assert Permissions.items_per_day(1) == 0
      assert Permissions.items_per_day(4) == 5
      assert Permissions.items_per_day(8) == -1
      assert Permissions.items_per_day(9) == 0
    end

    test "authenticator bits are dropped" do
      assert Permissions.clean_bank(0x20) == 0
      assert Permissions.clean_bank(0x3F) == 0x1F
    end

    # The client's "no limit" is the largest signed 64-bit number: GetRanks compares with it
    # (0x1406975a4) and the "No Limit" setters send it (0x14069a85a, 0x14069a95a).
    test "money limits: the client's no limit is the largest signed number" do
      assert Permissions.limit_to_wire(-1) == 0x7FFFFFFFFFFFFFFF
      assert Permissions.limit_to_wire(0) == 0
      assert Permissions.limit_to_wire(500) == 500
      assert Permissions.limit_from_wire(0x7FFFFFFFFFFFFFFF) == -1
      assert Permissions.limit_from_wire(0xFFFFFFFFFFFFFFFF) == -1
      assert Permissions.limit_from_wire(500) == 500
      assert Permissions.limit_from_wire(0x8000000000000000) == -1
    end

    # Money:GetAmount reads the limit as a signed number (0x140501fd5); Vendor.lua (1127, 1154)
    # and GuildBank.lua (621) take what was spent today from it and need more than nothing left.
    test "the leader and the council have credits left to repair and withdraw with (report 1946)" do
      ranks = Permissions.default_ranks(1, "Boss", "Officer", "Grunt")

      left =
        for rank <- ranks, column <- [:money_withdrawal_limit, :repair_limit] do
          <<signed::little-signed-64>> = <<Permissions.limit_to_wire(rank[column])::little-64>>
          {rank.index, min(2_000_000_000, signed)}
        end

      assert left == [
               {0, 2_000_000_000},
               {0, 2_000_000_000},
               {1, 2_000_000_000},
               {1, 2_000_000_000},
               {9, 0},
               {9, 0}
             ]
    end
  end

  describe "guild types" do
    test "sizes and counts per player" do
      assert Enum.map(1..7, &Types.max_members/1) == [500, 500, 30, 2, 3, 5, 20]
      assert Types.max_per_character(2) == 5
      assert Types.max_per_character(1) == 1
      assert Types.max_per_character(7) == 1
    end

    test "chat channels" do
      assert Types.channels(1) == {15, 16}
      assert Types.channels(2) == {17, nil}
      assert Types.channels(4) == nil
    end

    test "levels and costs come from the client's formulas" do
      assert Types.min_level(1) == 12
      assert Types.min_level(3) == 50
      assert Types.min_level(2) == 0
      assert Types.create_cost(1, false) == %{credits: 100_000, service_tokens: 0}
      assert Types.create_cost(2, false) == %{credits: 0, service_tokens: 0}
      assert Types.create_cost(7, false).credits == 50_000_000
      assert Types.create_cost(7, true) == %{credits: 0, service_tokens: 600}
      assert Types.influence_cap() == 2_500_000
      assert Types.daily_bonus() == 200_000
      assert Types.holomark_cost() == 100
    end

    test "circles and guilds cross factions, the PvP types and communities do not" do
      refute Types.faction_locked?(1)
      refute Types.faction_locked?(2)
      for type <- 3..7, do: assert(Types.faction_locked?(type), "type #{type}")
    end
  end

  describe "results" do
    test "codes are NexusForever's" do
      assert Result.code(:success) == 0
      assert Result.code(:guild_name_unavailable) == 34
      assert Result.code(:you_created) == 61
      assert Result.code(:cannot_delete_default_ranks) == 115
      assert Result.code(:invite_sent) == 117
      assert Result.atom(117) == :invite_sent
      assert Result.atom(9999) == :unknown
    end
  end

  describe "text rules" do
    test "guild and rank names" do
      assert Rules.valid_name?("Tank Commanders")
      assert Rules.valid_name?("O'Brien-Guild")
      assert Rules.valid_name?("Élite Gardes")
      refute Rules.valid_name?("ab")
      refute Rules.valid_name?(" leading")
      refute Rules.valid_name?("trailing ")
      refute Rules.valid_name?("two  spaces")
      refute Rules.valid_name?("bad<name>")
      refute Rules.valid_name?(String.duplicate("a", 31))
      refute Rules.valid_name?(nil)

      assert Rules.valid_rank_name?("Officer")
      assert Rules.valid_rank_name?("X")
      refute Rules.valid_rank_name?("")
      refute Rules.valid_rank_name?(String.duplicate("a", 17))
      assert Rules.valid_tab_name?(String.duplicate("a", 20))
      refute Rules.valid_tab_name?(String.duplicate("a", 21))
    end

    test "free text" do
      assert Rules.valid_note?("")
      assert Rules.valid_note?("tank, raids on Friday")
      refute Rules.valid_note?(String.duplicate("n", 33))
      refute Rules.valid_note?("two\nlines")
      assert Rules.valid_motd?(String.duplicate("m", 200))
      refute Rules.valid_motd?(String.duplicate("m", 201))
      refute Rules.valid_info?(String.duplicate("i", 401))
      assert Rules.valid_description?("We raid")
    end
  end

  describe "holomark" do
    defp part(id), do: %{id: id, ramps: [0, 0, 0]}

    test "parts must exist and fit their slot" do
      assert Rules.valid_standard?(%{background: part(4), foreground: part(5), scan_lines: part(6)})
      refute Rules.valid_standard?(%{background: part(5), foreground: part(4), scan_lines: part(6)})
      refute Rules.valid_standard?(%{background: part(999_999), foreground: part(5), scan_lines: part(6)})
      refute Rules.valid_standard?(nil)
    end

    test "dye ramps must be 0 or a DyeColorRamp row" do
      ok = %{background: %{id: 4, ramps: [1, 0, 0]}, foreground: part(5), scan_lines: part(6)}
      assert Rules.valid_standard?(ok)
      bad = %{ok | background: %{id: 4, ramps: [999_999, 0, 0]}}
      refute Rules.valid_standard?(bad)
    end
  end

  describe "perks" do
    test "the bank tab perks are a chain of five" do
      assert Rules.tab_perks() == %{1 => 36, 2 => 3, 3 => 7, 4 => 8, 5 => 9}
      assert Rules.bank_tab_count(%{}) == 0
      assert Rules.bank_tab_count(%{36 => nil}) == 1
      assert Rules.bank_tab_count(%{36 => nil, 3 => nil, 7 => nil}) == 3
    end

    test "purchase checks" do
      assert Rules.check_purchase(36, %{}, [], 100_000) == :ok
      assert Rules.check_purchase(36, %{}, [], 99_999) == {:error, :insufficient_influence}
      assert Rules.check_purchase(36, %{36 => nil}, [], 1_000_000) == {:error, :already_unlocked}
      assert Rules.check_purchase(3, %{}, [], 1_000_000) == {:error, :requires_perk}
      assert Rules.check_purchase(3, %{36 => nil}, [], 250_000) == :ok
      assert Rules.check_purchase(16, %{}, [], 1_000_000) == {:error, :requires_achievement}
      assert Rules.check_purchase(16, %{}, [2948], 300_000) == :ok
      assert Rules.check_purchase(123_456, %{}, [], 0) == {:error, :does_not_exist}
    end
  end

  describe "time" do
    test "the bank day is the UTC date" do
      assert Rules.bank_day(~U[2026-10-13 23:59:59Z]) == ~D[2026-10-13]
      assert Rules.bank_day(~U[2026-10-14 00:00:00Z]) == ~D[2026-10-14]
    end

    test "days offline are positive and never read as online" do
      now = ~U[2026-10-13 12:00:00Z]
      assert Rules.days_offline(~U[2026-10-12 12:00:00Z], now) == 1.0
      assert Rules.days_offline(now, now) > 0
      assert Rules.days_offline(nil, now) > 0
    end
  end
end
