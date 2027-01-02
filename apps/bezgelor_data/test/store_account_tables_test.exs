defmodule BezgelorData.StoreAccountTablesTest do
  @moduledoc """
  The client tables behind the account layer, costumes, dyes and vanity pets
  (extracted by tools/tbl_extractor/extract_game_data.py): row counts as in the
  client's .tbl files and a few known rows.
  """
  use ExUnit.Case

  alias BezgelorData.Store

  test "account currency types (17 rows; service token is 9)" do
    assert length(Store.list(:account_currency_types)) == 17
    assert {:ok, %{accountItemId: 165}} = Store.get_account_currency_type(9)
  end

  test "resource conversions (90 rows, 64 groups): Tremor Ridge's Town Mineralogist offers 18" do
    assert length(Store.list(:resource_conversions)) == 90
    assert length(Store.list(:resource_conversion_groups)) == 64
    assert {:ok, %{resourceConversionGroupId: 11}} = Store.get_creature_full(13_546)
    assert Store.resource_conversion_group(11) == [18]
    assert Store.resource_conversion_group(0) == []

    # One Pure Loftite Fragment for 20 reputation with the Algoroc Accord.
    assert {:ok,
            %{
              resourceConversionTypeEnum: 1,
              sourceId: 6998,
              sourceCount: 1,
              targetId: 260,
              targetCount: 20
            }} = Store.get_resource_conversion(18)
  end

  test "entitlements: CostumeSlots (3) is a character entitlement of at most 8" do
    assert length(Store.list(:entitlements)) == 60
    assert {:ok, %{maxCount: 8, flags: 1}} = Store.get_entitlement(3)
    assert {:ok, %{maxCount: 2000, flags: 0}} = Store.get_entitlement(36)
  end

  test "account items (2,219) can grant an item, an entitlement or a currency" do
    assert length(Store.list(:account_items)) == 2219
    assert {:ok, %{item2Id: 175, entitlementId: 0}} = Store.get_account_item(1)
  end

  test "generic unlocks are all account-scope dyes" do
    entries = Store.list(:generic_unlock_entries)
    assert length(entries) == 251
    assert Enum.all?(entries, &(&1.genericUnlockTypeEnum == 1))
    assert length(Store.list(:generic_unlock_sets)) == 251
    assert {:ok, %{unlockObject: 7}} = Store.get_generic_unlock_entry(1)
    assert {:ok, %{genericUnlockEntryId00: 1}} = Store.get_generic_unlock_set(1)
  end

  test "dye items name their generic unlock set" do
    assert Store.item_generic_unlock_set(29004) == 101
    assert Store.item_generic_unlock_set(1) == 0
  end

  test "dye color ramps (422) with their cost multiplier" do
    assert length(Store.list(:dye_color_ramps)) == 422
    assert {:ok, %{rampIndex: 1, costMultiplier: 0.35}} = Store.get_dye_color_ramp(2)
  end

  test "item displays with dye channels" do
    # ItemDisplay 1 (a sword) has no dye channels; the table only holds displays that do.
    assert Store.item_display_dye_channels(1) == 0
    assert Enum.all?(Store.list(:item_display_dyes), &(&1.dyeChannelFlags in 1..7))
    assert length(Store.list(:item_display_dyes)) == 3849
  end

  test "pet flair (336 rows)" do
    assert length(Store.list(:pet_flairs)) == 336
    assert {:ok, %{unlockBitIndex00: 127, spell4Id: 63551}} = Store.get_pet_flair(1)
  end

  test "reward properties and the GameFormulas the costume code reads" do
    assert length(Store.list(:reward_properties)) == 34
    assert length(Store.list(:reward_property_premium_modifiers)) == 125
    # 602: dye cost per channel (credits), the level exponent; 1176: service token price;
    # 1203: costume unlock cap; 1326: quality factors
    assert {:ok, %{dataint0: 384, dataint01: 256, dataint02: 128, datafloat0: 5.0}} = Store.get_game_formula(602)
    assert {:ok, %{dataint0: 10}} = Store.get_game_formula(1176)
    assert {:ok, %{dataint0: 350}} = Store.get_game_formula(1203)
    assert {:ok, %{datafloat0: 1.0, datafloat01: 0.8, datafloat02: 0.7}} = Store.get_game_formula(1326)
  end

  # (the configured format is a function of bezgelor_core, which this app does not have)
  @plain [format: "$message\n"]

  describe "the start says which of the Convert button's two tables is missing" do
    for {table, file, other} <- [
          {:resource_conversions, "ResourceConversion.json", "ResourceConversionGroup.json"},
          {:resource_conversion_groups, "ResourceConversionGroup.json", "ResourceConversion.json"}
        ] do
      test "#{file}" do
        ets = :"bezgelor_data_#{unquote(table)}"
        rows = :ets.tab2list(ets)
        assert rows != []
        on_exit(fn -> :ets.insert(ets, rows) end)
        :ets.delete_all_objects(ets)

        log = ExUnit.CaptureLog.capture_log(@plain, &Store.report_no_conversions/0)
        assert log =~ "#{unquote(file)} is missing or empty: the Convert button works nowhere."
        refute log =~ unquote(other)
      end
    end

    test "and nothing when both are there" do
      refute ExUnit.CaptureLog.capture_log(@plain, &Store.report_no_conversions/0) =~
               "Convert button"
    end
  end
end
