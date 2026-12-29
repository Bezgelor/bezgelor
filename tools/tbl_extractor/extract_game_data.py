#!/usr/bin/env python3
"""
Extract WildStar game data and prepare it for Bezgelor.

This script extracts specific .tbl files needed by the Bezgelor server
and converts them to the JSON format expected by BezgelorData.

Usage:
    python extract_game_data.py <tbl_directory> [output_directory]

If output_directory is not specified, outputs to ../../apps/bezgelor_data/priv/data/
"""

import argparse
import json
import os
import sys
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from tbl_extractor import TblExtractor


# Mapping of .tbl files to output filenames and transformations
TABLE_CONFIG = {
    'Creature2.tbl': {
        'output': 'creatures.json',
        'key': 'creatures',
        'transform': lambda records: [transform_creature(r) for r in records if should_include_creature(r)]
    },
    'WorldZone.tbl': {
        'output': 'zones.json',
        'key': 'zones',
        'transform': lambda records: [transform_zone(r) for r in records if should_include_zone(r)]
    },
    'Spell4.tbl': {
        'output': 'spells.json',
        'key': 'spells',
        'transform': lambda records: [transform_spell(r) for r in records]
    },
    'Item2.tbl': {
        'output': 'items.json',
        'key': 'items',
        'transform': lambda records: transform_items(records)
    },
    # Raw client tables (uppercase ID, loaded with Store.load_client_table)
    'SpellCoolDown.tbl': {
        'output': 'SpellCoolDown.json',
        'key': 'spellcooldown',
        'transform': lambda records: records
    },
    'Spell4Effects.tbl': {
        'output': 'Spell4Effects.json',
        'key': 'spell4effects',
        # 131k rows x 42 columns, mostly zero: omit zero fields (readers default to 0).
        'transform': lambda records: [sparse(r, keep=('ID', 'spellId')) for r in records],
        'compact': True
    },
    'Spell4Telegraph.tbl': {
        'output': 'Spell4Telegraph.json',
        'key': 'spell4telegraph',
        'transform': lambda records: records,
        'compact': True
    },
    'TelegraphDamage.tbl': {
        'output': 'TelegraphDamage.json',
        'key': 'telegraphdamage',
        'transform': lambda records: records,
        'compact': True
    },
    # Damage formulas and unit property defaults (DamageCalculator)
    'GameFormula.tbl': {
        'output': 'GameFormula.json',
        'key': 'gameformula',
        'transform': lambda records: records,
        'compact': True
    },
    # Travel (NexusForever Player.TeleportTo, ClientRapidTransportHandler):
    # valid destination worlds and the Rapid Transport nodes.
    'World.tbl': {
        'output': 'World.json',
        'key': 'world',
        # Instanced maps (F4) also read the level scaling columns.
        'transform': lambda records: [select_fields(r, ['ID', 'assetPath', 'flags', 'type', 'localizedTextIdName',
                                                        'minItemLevel', 'maxItemLevel', 'primeLevelOffset', 'primeLevelMax',
                                                        'veteranTierScalingType', 'rewardRotationContentId']) for r in records],
        'compact': True
    },
    # Instance portals (F4): name, level range, expected completion time and
    # portal type of the units with a Creature2.instancePortalId.
    'InstancePortal.tbl': {
        'output': 'InstancePortal.json',
        'key': 'instanceportal',
        'transform': lambda records: records,
        'compact': True
    },
    # Matching (group finder): the 99 maps, the 69 game types (match type, team
    # size, level range, timings) and the random-queue rewards.
    'MatchingGameMap.tbl': {
        'output': 'MatchingGameMap.json',
        'key': 'matchinggamemap',
        'transform': lambda records: records,
        'compact': True
    },
    'MatchingGameType.tbl': {
        'output': 'MatchingGameType.json',
        'key': 'matchinggametype',
        'transform': lambda records: records,
        'compact': True
    },
    'MatchingRandomReward.tbl': {
        'output': 'MatchingRandomReward.json',
        'key': 'matchingrandomreward',
        'transform': lambda records: records,
        'compact': True
    },
    'TaxiNode.tbl': {
        'output': 'TaxiNode.json',
        'key': 'taxinode',
        'transform': lambda records: records,
        'compact': True
    },
    # Flight-path taxis: the hops between taxi nodes, each with the Spline2 its
    # flight follows (see transform_taxi_routes).
    'TaxiRoute.tbl': {
        'output': 'TaxiRoute.json',
        'key': 'taxiroute',
        'transform': lambda records: transform_taxi_routes(records),
        'compact': True
    },
    'UnitProperty2.tbl': {
        'output': 'UnitProperty2.json',
        'key': 'unitproperty2',
        'transform': lambda records: [select_fields(r, ['ID', 'enumName', 'defaultValue', 'flags', 'valuePerPoint', 'localizedTextId', 'itemCraftingGroupFlagBitMask', 'equippedSlotFlags']) for r in records],
        'compact': True
    },
    # Creature default properties: CreatureLevel values x archetype, difficulty
    # and tier multipliers (NexusForever NonPlayerEntity.CalculateDefaultProperty)
    'CreatureLevel.tbl': {
        'output': 'CreatureLevel.json',
        'key': 'creaturelevel',
        'transform': lambda records: [columns(r, 'unitPropertyValue', 'values') for r in records],
        'compact': True
    },
    'Creature2ArcheType.tbl': {
        'output': 'Creature2ArcheType.json',
        'key': 'creature2archetype',
        'transform': lambda records: [columns(r, 'unitPropertyMultiplier', 'multipliers') for r in records],
        'compact': True
    },
    'Creature2Difficulty.tbl': {
        'output': 'Creature2Difficulty.json',
        'key': 'creature2difficulty',
        # clusterContributionValueDifficulty weighs creatures for kill experience
        'transform': lambda records: [
            {**columns(r, 'unitPropertyMultiplier', 'multipliers'),
             'clusterContributionValueDifficulty': r.get('clusterContributionValueDifficulty', 0.0)}
            for r in records],
        'compact': True
    },
    'Creature2Tier.tbl': {
        'output': 'Creature2Tier.json',
        'key': 'creature2tier',
        'transform': lambda records: [columns(r, 'unitPropertyMultiplier', 'multipliers') for r in records],
        'compact': True
    },
    # Per-creature property values that replace the CreatureLevel x multiplier
    # default (BezgelorWorld.CreatureProperties); one record per Creature2 id,
    # `properties` = [[UnitProperty2 id, value], ...].
    'Creature2OverrideProperties.tbl': {
        'output': 'Creature2OverrideProperties.json',
        'key': 'creature2overrideproperties',
        'transform': lambda records: transform_creature_overrides(records),
        'compact': True
    },
    # Item property calculation (NexusForever ItemInfo.CalculateProperties).
    # items.json carries family/category/type/budget/stat ids and power level;
    # Item2SupportPower adds the support power split for items that have one.
    'Item2SupportPower': {
        'source': 'Item2.tbl',
        'output': 'Item2SupportPower.json',
        'key': 'item2supportpower',
        'transform': lambda records: [
            {'ID': r['ID'], 'supportPowerPercentage': r['supportPowerPercentage']}
            for r in records if r.get('supportPowerPercentage')],
        'compact': True
    },
    # Vendor prices (NexusForever ItemInfo.CalculateVendorBuyAmount/SellAmount):
    # explicit currency costs and the purchase stack size, for items that have
    # any; the rest are priced by formula from power level and quality.
    'Item2VendorPrice': {
        'source': 'Item2.tbl',
        'output': 'Item2VendorPrice.json',
        'key': 'item2vendorprice',
        'transform': lambda records: [
            select_fields(r, ['ID', 'buyFromVendorStackCount',
                              'currencyTypeId0', 'currencyTypeId1',
                              'currencyAmount0', 'currencyAmount1',
                              'currencyTypeId0SellToVendor', 'currencyTypeId1SellToVendor',
                              'currencyAmount0SellToVendor', 'currencyAmount1SellToVendor'])
            for r in records
            if r.get('currencyTypeId0') or r.get('currencyTypeId1')
            or r.get('currencyTypeId0SellToVendor') or r.get('currencyTypeId1SellToVendor')
            or r.get('buyFromVendorStackCount', 1) != 1],
        'compact': True
    },
    'Item2Family.tbl': {
        'output': 'Item2Family.json',
        'key': 'item2family',
        'transform': lambda records: [select_fields(r, ['ID', 'flags', 'vendorMultiplier']) for r in records],
        'compact': True
    },
    'Item2Category.tbl': {
        'output': 'Item2Category.json',
        'key': 'item2category',
        'transform': lambda records: [select_fields(r, ['ID', 'flags', 'armorModifier', 'item2FamilyId', 'vendorMultiplier']) for r in records],
        'compact': True
    },
    'ItemSlot.tbl': {
        'output': 'ItemSlot.json',
        'key': 'itemslot',
        'transform': lambda records: [select_fields(r, ['ID', 'EnumName', 'equippedSlotFlags', 'armorModifier', 'itemLevelModifier']) for r in records],
        'compact': True
    },
    'ItemBudget.tbl': {
        'output': 'ItemBudget.json',
        'key': 'itembudget',
        'transform': lambda records: [columns(r, 'budget', 'budgets') for r in records],
        'compact': True
    },
    # Account layer (NexusForever Account/*, GameTable AccountCurrencyType,
    # AccountItem, Entitlement, GenericUnlockEntry/Set, RewardProperty*)
    'AccountCurrencyType.tbl': {
        'output': 'AccountCurrencyType.json',
        'key': 'accountcurrencytype',
        'transform': lambda records: [select_fields(r, ['ID', 'localizedTextId', 'accountItemId']) for r in records],
        'compact': True
    },
    'AccountItem.tbl': {
        'output': 'AccountItem.json',
        'key': 'accountitem',
        'transform': lambda records: [
            select_fields(r, ['ID', 'flags', 'item2Id', 'entitlementId', 'entitlementCount',
                              'entitlementScopeEnum', 'instantEventEnum', 'accountCurrencyEnum',
                              'accountCurrencyAmount', 'prerequisiteId', 'accountItemCooldownGroupId',
                              'genericUnlockSetId'])
            for r in records],
        'compact': True
    },
    'Entitlement.tbl': {
        'output': 'Entitlement.json',
        'key': 'entitlement',
        'transform': lambda records: [
            select_fields(r, ['ID', 'maxCount', 'flags', 'spell4IdPersistentBuff', 'characterTitleId',
                              'localizedTextIdName'])
            for r in records],
        'compact': True
    },
    'GenericUnlockEntry.tbl': {
        'output': 'GenericUnlockEntry.json',
        'key': 'genericunlockentry',
        'transform': lambda records: [
            select_fields(r, ['ID', 'genericUnlockTypeEnum', 'unlockObject', 'localizedTextIdDescription'])
            for r in records],
        'compact': True
    },
    'GenericUnlockSet.tbl': {
        'output': 'GenericUnlockSet.json',
        'key': 'genericunlockset',
        'transform': lambda records: records,
        'compact': True
    },
    # Items that unlock generic unlock sets (dyes): ClientItemGenericUnlock
    'Item2GenericUnlock': {
        'source': 'Item2.tbl',
        'output': 'Item2GenericUnlock.json',
        'key': 'item2genericunlock',
        'transform': lambda records: [
            {'ID': r['ID'], 'genericUnlockSetId': r['genericUnlockSetId']}
            for r in records if r.get('genericUnlockSetId')],
        'compact': True
    },
    # Items that start a quest when used (Quest2IdActivation) and items that only
    # appear to a player on a given quest (Quest2IdActivationRequired): Zone.PlayerQuests.accept
    'Item2QuestActivation': {
        'source': 'Item2.tbl',
        'output': 'Item2QuestActivation.json',
        'key': 'item2questactivation',
        'transform': lambda records: [
            {'ID': r['ID'], 'quest2IdActivation': r['quest2IdActivation'],
             'quest2IdActivationRequired': r['quest2IdActivationRequired']}
            for r in records if r.get('quest2IdActivation') or r.get('quest2IdActivationRequired')],
        'compact': True
    },
    'RewardProperty.tbl': {
        'output': 'RewardProperty.json',
        'key': 'rewardproperty',
        'transform': lambda records: [select_fields(r, ['ID', 'rewardModifierValueTypeEnum']) for r in records],
        'compact': True
    },
    'RewardPropertyPremiumModifier.tbl': {
        'output': 'RewardPropertyPremiumModifier.json',
        'key': 'rewardpropertypremiummodifier',
        'transform': lambda records: records,
        'compact': True
    },
    # Costumes and dyes (NexusForever CostumeManager, GameTable DyeColorRamp, ItemDisplay)
    'DyeColorRamp.tbl': {
        'output': 'DyeColorRamp.json',
        'key': 'dyecolorramp',
        'transform': lambda records: [
            select_fields(r, ['ID', 'flags', 'localizedTextIdName', 'rampIndex', 'costMultiplier',
                              'componentMapEnum', 'prerequisiteId'])
            for r in records],
        'compact': True
    },
    # The default colours of an item's model (Item2.itemColorSetId): one DyeColorRamp per dye channel
    'ItemColorSet.tbl': {
        'output': 'ItemColorSet.json',
        'key': 'itemcolorset',
        'transform': lambda records: [
            select_fields(r, ['ID', 'dyeColorRampId00', 'dyeColorRampId01', 'dyeColorRampId02'])
            for r in records],
        'compact': True
    },
    # ItemDisplay rows that have dye channels (bit n = channel n can be dyed), and their default colours
    'ItemDisplayDye': {
        'source': 'ItemDisplay.tbl',
        'output': 'ItemDisplayDye.json',
        'key': 'itemdisplaydye',
        'transform': lambda records: [
            select_fields(r, ['ID', 'dyeChannelFlags', 'itemColorSetId'])
            for r in records if r.get('dyeChannelFlags')],
        'compact': True
    },
    # Storefront, reward tracks and the daily login reward (BezgelorWorld.Storefront,
    # BezgelorWorld.Rewards). The client has no offers or prices: the catalog is
    # designed from AccountItem + Item2 + StoreDisplayInfo.
    'StoreDisplayInfo.tbl': {
        'output': 'StoreDisplayInfo.json',
        'key': 'storedisplayinfo',
        'transform': lambda records: records,
        'compact': True
    },
    'StoreLink.tbl': {
        'output': 'StoreLink.json',
        'key': 'storelink',
        'transform': lambda records: records,
        'compact': True
    },
    'RewardTrack.tbl': {
        'output': 'RewardTrack.json',
        'key': 'rewardtrack',
        'transform': lambda records: records,
        'compact': True
    },
    'RewardTrackRewards.tbl': {
        'output': 'RewardTrackRewards.json',
        'key': 'rewardtrackrewards',
        'transform': lambda records: records,
        'compact': True
    },
    # Account currencies the reward rotations can pay (Quest2Reward type 10 RotationEssence)
    'RewardRotationEssence.tbl': {
        'output': 'RewardRotationEssence.json',
        'key': 'rewardrotationessence',
        'transform': lambda records: records,
        'compact': True
    },
    # The reward rotations' bonuses (the essence multiplier of a rotation) and items
    'RewardRotationModifier.tbl': {
        'output': 'RewardRotationModifier.json',
        'key': 'rewardrotationmodifier',
        'transform': lambda records: records,
        'compact': True
    },
    'RewardRotationItem.tbl': {
        'output': 'RewardRotationItem.json',
        'key': 'rewardrotationitem',
        'transform': lambda records: records,
        'compact': True
    },
    # DailyLoginReward has a lower-case `id` column; the loader wants `ID`.
    'DailyLoginReward.tbl': {
        'output': 'DailyLoginReward.json',
        'key': 'dailyloginreward',
        'transform': lambda records: [dict({'ID': r['id']}, **{k: v for k, v in r.items() if k != 'id'}) for r in records],
        'compact': True
    },
    # Vanity pet flair (NexusForever PetCustomisationManager)
    'PetFlair.tbl': {
        'output': 'PetFlair.json',
        'key': 'petflair',
        'transform': lambda records: records,
        'compact': True
    },
    # Tradeskills, crafting and gathering (BezgelorData.Tradeskills; designed
    # from the client, NexusForever has the table models only).
    'Tradeskill.tbl': {'output': 'Tradeskill.json', 'key': 'tradeskill',
                       'transform': lambda records: records, 'compact': True},
    'TradeskillTier.tbl': {'output': 'TradeskillTier.json', 'key': 'tradeskilltier',
                           'transform': lambda records: records, 'compact': True},
    # Each schematic gets `taughtBySpell`: some Spell4Effects GiveSchematic (38)
    # effect teaches it (a schematic item, a vendor recipe, a quest reward), so it
    # is not learned automatically with its tier.
    'TradeskillSchematic2.tbl': {'output': 'TradeskillSchematic2.json', 'key': 'tradeskillschematic2',
                                 'transform': lambda records: transform_schematics(records), 'compact': True},
    'TradeskillAdditive.tbl': {'output': 'TradeskillAdditive.json', 'key': 'tradeskilladditive',
                               'transform': lambda records: records, 'compact': True},
    'TradeskillCatalyst.tbl': {'output': 'TradeskillCatalyst.json', 'key': 'tradeskillcatalyst',
                               'transform': lambda records: records, 'compact': True},
    'TradeskillCatalystOrdering.tbl': {'output': 'TradeskillCatalystOrdering.json',
                                       'key': 'tradeskillcatalystordering',
                                       'transform': lambda records: records, 'compact': True},
    'TradeskillTalentTier.tbl': {'output': 'TradeskillTalentTier.json', 'key': 'tradeskilltalenttier',
                                 'transform': lambda records: records, 'compact': True},
    'TradeskillBonus.tbl': {
        'output': 'TradeskillBonus.json',
        'key': 'tradeskillbonus',
        # The icon is UI only.
        'transform': lambda records: [{k: v for k, v in r.items() if k != 'iconPath'} for r in records],
        'compact': True
    },
    'TradeskillHarvestingInfo.tbl': {'output': 'TradeskillHarvestingInfo.json', 'key': 'tradeskillharvestinginfo',
                                     'transform': lambda records: records, 'compact': True},
    'TradeskillMaterial.tbl': {'output': 'TradeskillMaterial.json', 'key': 'tradeskillmaterial',
                               'transform': lambda records: records, 'compact': True},
    'TradeskillMaterialCategory.tbl': {'output': 'TradeskillMaterialCategory.json',
                                       'key': 'tradeskillmaterialcategory',
                                       'transform': lambda records: records, 'compact': True},
    # Tradeskill achievement rewards: talent points and schematics
    'TradeskillAchievementReward.tbl': {'output': 'TradeskillAchievementReward.json',
                                        'key': 'tradeskillachievementreward',
                                        'transform': lambda records: records, 'compact': True},
    'TradeskillProficiency.tbl': {'output': 'TradeskillProficiency.json', 'key': 'tradeskillproficiency',
                                  'transform': lambda records: records, 'compact': True},
    # The items that are crafting additives or catalysts (Item2.tradeskillAdditiveId,
    # tradeskillCatalystId), with their category (materials are looked up through
    # TradeskillMaterial).
    'Item2Tradeskill': {
        'source': 'Item2.tbl',
        'output': 'Item2Tradeskill.json',
        'key': 'item2tradeskill',
        'transform': lambda records: [
            select_fields(r, ['ID', 'tradeskillAdditiveId', 'tradeskillCatalystId', 'item2CategoryId',
                              'powerLevel', 'itemQualityId'])
            for r in records if r.get('tradeskillAdditiveId') or r.get('tradeskillCatalystId')],
        'compact': True
    },
    # Salvage (items that can be broken into materials: an item type at a power
    # level, or one named item), item qualities (salvage crit chance, rune slots
    # per quality, rune cost) and the fixed rune sockets of items.
    'Salvage.tbl': {'output': 'Salvage.json', 'key': 'salvage',
                    'transform': lambda records: records, 'compact': True},
    'SalvageException.tbl': {'output': 'SalvageException.json', 'key': 'salvageexception',
                             'transform': lambda records: records, 'compact': True},
    'ItemQuality.tbl': {'output': 'ItemQuality.json', 'key': 'itemquality',
                        'transform': lambda records: [
                            select_fields(r, ['ID', 'salvageCritChance', 'runeCostMultiplier', 'defaultRunes', 'maxRunes'])
                            for r in records],
                        'compact': True},
    'ItemRuneInstance.tbl': {'output': 'ItemRuneInstance.json', 'key': 'itemruneinstance',
                             'transform': lambda records: records, 'compact': True},
    # Rune sets: a set's bonuses (itemSetBonusId00-11), each with the set power it
    # needs and a property offset or scalar, or a spell.
    'ItemSet.tbl': {'output': 'ItemSet.json', 'key': 'itemset',
                    'transform': lambda records: [
                        {'ID': r['ID'], 'bonuses': [v for v in columns(r, 'itemSetBonusId', 'v')['v'] if v]}
                        for r in records],
                    'compact': True},
    'ItemSetBonus.tbl': {'output': 'ItemSetBonus.json', 'key': 'itemsetbonus',
                         'transform': lambda records: records, 'compact': True},
    # Item imbuements: the quests an item asks for in order (quest2Id00-14), the
    # reward of each (itemImbuementRewardId00-14), and the items that carry one.
    'ItemImbuement.tbl': {'output': 'ItemImbuement.json', 'key': 'itemimbuement',
                          'transform': lambda records: records, 'compact': True},
    'ItemImbuementReward.tbl': {'output': 'ItemImbuementReward.json', 'key': 'itemimbuementreward',
                                'transform': lambda records: records, 'compact': True},
    'Item2Imbuement': {
        'source': 'Item2.tbl',
        'output': 'Item2Imbuement.json',
        'key': 'item2imbuement',
        'transform': lambda records: [
            select_fields(r, ['ID', 'itemImbuementId'])
            for r in records if r['itemImbuementId']],
        'compact': True},
    # The items with fixed rune sockets (Item2.itemRuneInstanceId -> ItemRuneInstance).
    'Item2RuneInstance': {
        'source': 'Item2.tbl',
        'output': 'Item2RuneInstance.json',
        'key': 'item2runeinstance',
        'transform': lambda records: [
            select_fields(r, ['ID', 'itemRuneInstanceId'])
            for r in records if r.get('itemRuneInstanceId')],
        'compact': True
    },
    # The creatures tradeskills use: harvest nodes (tradeskillHarvestingInfoId),
    # crafting stations (tradeSkillIdStation) and tradeskill trainers
    # (tradeSkillIdTrainer).
    'TradeskillCreatures': {
        'source': 'Creature2.tbl',
        'output': 'TradeskillCreatures.json',
        'key': 'tradeskillcreatures',
        'transform': lambda records: [
            {'ID': r['ID'], 'tradeskillHarvestingInfoId': r['tradeskillHarvestingInfoId'],
             'tradeSkillIdStation': r['tradeSkillIdStation'], 'tradeSkillIdTrainer': r['tradeSkillIdTrainer'],
             'localizedTextIdName': r['localizedTextIdName'], 'minLevel': r['minLevel'], 'maxLevel': r['maxLevel'],
             'spell4IdActivate00': r['spell4IdActivate00'], 'activateSpellCastTime': r['activateSpellCastTime'],
             'activateSpellMaxRange': r['activateSpellMaxRange']}
            for r in records
            if r.get('tradeskillHarvestingInfoId') or r.get('tradeSkillIdStation') or r.get('tradeSkillIdTrainer')],
        'compact': True
    },
    # Housing (NexusForever Game/Housing, BezgelorWorld.Housing): decor, plots,
    # plugs (FABkits), properties, residences, remodel options, contributions,
    # neighbourhoods, housing maps, decor limits and plug build timings.
    'HousingDecorInfo.tbl': {
        'output': 'HousingDecorInfo.json',
        'key': 'housingdecorinfo',
        'transform': lambda records: [
            select_fields(r, ['ID', 'housingDecorTypeId', 'hookTypeId', 'localizedTextIdName', 'flags',
                              'hookAssetId', 'cost', 'costCurrencyTypeId', 'creature2IdActiveProp',
                              'prerequisiteIdUnlock', 'spell4IdInteriorBuff', 'housingDecorLimitCategoryId',
                              'minScale', 'maxScale'])
            for r in records],
        'compact': True
    },
    'HousingPlotInfo.tbl': {'output': 'HousingPlotInfo.json', 'key': 'housingplotinfo',
                            'transform': lambda records: records, 'compact': True},
    'HousingPlotType.tbl': {'output': 'HousingPlotType.json', 'key': 'housingplottype',
                            'transform': lambda records: records, 'compact': True},
    'HousingPlugItem.tbl': {
        'output': 'HousingPlugItem.json',
        'key': 'housingplugitem',
        # The screenshot sprites are UI only.
        'transform': lambda records: [
            {k: v for k, v in r.items() if not k.startswith('screenshotSprite')} for r in records],
        'compact': True
    },
    'HousingPropertyInfo.tbl': {'output': 'HousingPropertyInfo.json', 'key': 'housingpropertyinfo',
                                'transform': lambda records: records, 'compact': True},
    'HousingResidenceInfo.tbl': {'output': 'HousingResidenceInfo.json', 'key': 'housingresidenceinfo',
                                 'transform': lambda records: records, 'compact': True},
    'HousingWallpaperInfo.tbl': {'output': 'HousingWallpaperInfo.json', 'key': 'housingwallpaperinfo',
                                 'transform': lambda records: records, 'compact': True},
    'HousingContributionInfo.tbl': {'output': 'HousingContributionInfo.json', 'key': 'housingcontributioninfo',
                                    'transform': lambda records: records, 'compact': True},
    'HousingNeighborhoodInfo.tbl': {'output': 'HousingNeighborhoodInfo.json', 'key': 'housingneighborhoodinfo',
                                    'transform': lambda records: records, 'compact': True},
    'HousingMapInfo.tbl': {'output': 'HousingMapInfo.json', 'key': 'housingmapinfo',
                           'transform': lambda records: records, 'compact': True},
    'HousingDecorLimitCategory.tbl': {'output': 'HousingDecorLimitCategory.json', 'key': 'housingdecorlimitcategory',
                                      'transform': lambda records: records, 'compact': True},
    'HousingDecorType.tbl': {'output': 'HousingDecorType.json', 'key': 'housingdecortype',
                             'transform': lambda records: records, 'compact': True},
    'HousingBuild.tbl': {
        'output': 'HousingBuild.json',
        'key': 'housingbuild',
        'transform': lambda records: [{k: v for k, v in r.items() if k != 'assetPath'} for r in records],
        'compact': True
    },
    # Warplots (BezgelorData.Warplots): what a warplot plug is in a match (upgrade costs in Nano-Paks,
    # maintenance, abilities) and the summon spell of each boss token.
    'HousingWarplotPlugInfo.tbl': {'output': 'HousingWarplotPlugInfo.json', 'key': 'housingwarplotpluginfo',
                                   'transform': lambda records: records, 'compact': True},
    'HousingWarplotBossToken.tbl': {'output': 'HousingWarplotBossToken.json', 'key': 'housingwarplotbosstoken',
                                    'transform': lambda records: records, 'compact': True},
    # Items that are boss tokens (BezgelorData.Warplots)
    'Item2WarplotBossToken': {
        'source': 'Item2.tbl',
        'output': 'Item2WarplotBossToken.json',
        'key': 'item2warplotbosstoken',
        'transform': lambda records: [
            {'ID': r['ID'], 'housingWarplotBossTokenId': r['housingWarplotBossTokenId']}
            for r in records if r.get('housingWarplotBossTokenId')],
        'compact': True
    },
    # Items that are decor (ClientHousingAddItemToCrate: the item becomes crated decor)
    'Item2HousingDecor': {
        'source': 'Item2.tbl',
        'output': 'Item2HousingDecor.json',
        'key': 'item2housingdecor',
        'transform': lambda records: [
            {'ID': r['ID'], 'housingDecorInfoId': r['housingDecorInfoId']}
            for r in records if r.get('housingDecorInfoId')],
        'compact': True
    },
    # Guilds (NexusForever GuildManager): perks (influence costs, prerequisites),
    # rank permission bits (row id = bit index) and holomark parts
    'GuildPerk.tbl': {
        'output': 'GuildPerk.json',
        'key': 'guildperk',
        'transform': lambda records: records,
        'compact': True
    },
    'GuildPermission.tbl': {
        'output': 'GuildPermission.json',
        'key': 'guildpermission',
        'transform': lambda records: records,
        'compact': True
    },
    'GuildStandardPart.tbl': {
        'output': 'GuildStandardPart.json',
        'key': 'guildstandardpart',
        'transform': lambda records: records,
        'compact': True
    },
    # Threshold (multi-tap) spells: the spell each further press casts
    # Spell4Prerequisites: the event-kind flags of spell prerequisite 92
    'Spell4Prerequisites.tbl': {
        'output': 'Spell4Prerequisites.json',
        'key': 'spell4prerequisites',
        'transform': lambda records: records,
        'compact': True
    },
    # Spell4Modification: what a ModifySpell (55) effect row changes in the spells it selects
    'Spell4Modification.tbl': {
        'output': 'Spell4Modification.json',
        'key': 'spell4modification',
        'transform': lambda records: [
            select_fields(r, ['ID', 'spell4EffectsId', 'modificationParameterEnum', 'priority',
                              'modificationTypeEnum', 'data00', 'data01', 'data02', 'data03'])
            for r in records],
        'compact': True
    },
    # Spell4EffectModification: what a ModifySpellEffect (56) row changes in the effect rows it
    # selects; SpellEffectType: how each effect type's dataBits are read (float, signed, unsigned);
    # Spell4EffectGroupList: the effect groups of an effect row (its spell4EffectGroupListId)
    'Spell4EffectModification.tbl': {
        'output': 'Spell4EffectModification.json',
        'key': 'spell4effectmodification',
        'transform': lambda records: [
            select_fields(r, ['ID', 'spell4EffectsId', 'effectTypeEnum', 'modificationParameterEnum',
                              'priority', 'modificationTypeEnum', 'data00', 'data01', 'data02', 'data03'])
            for r in records],
        'compact': True
    },
    'SpellEffectType.tbl': {
        'output': 'SpellEffectType.json',
        'key': 'spelleffecttype',
        'transform': lambda records: records,
        'compact': True
    },
    'Spell4EffectGroupList.tbl': {
        'output': 'Spell4EffectGroupList.json',
        'key': 'spell4effectgrouplist',
        'transform': lambda records: [
            {'ID': r['ID'],
             'groups': [v for k, v in r.items() if k.startswith('spell4EffectGroupId') and v]}
            for r in records],
        'compact': True
    },
    'Spell4Thresholds.tbl': {
        'output': 'Spell4Thresholds.json',
        'key': 'spell4thresholds',
        'transform': lambda records: [
            select_fields(r, ['ID', 'spell4IdParent', 'spell4IdToCast', 'orderIndex',
                              'thresholdDuration', 'vitalEnumCostType00', 'vitalEnumCostType01',
                              'vitalCostValue00', 'vitalCostValue01'])
            for r in records],
        'compact': True
    },
    # Spell casting prerequisites, costs, flags and event links kept apart from spells.json
    # (Spell.Caster, Spell.Vital): innate vital costs (innateCostType/innateCost, with
    # innateCostEMMId for spells that spend all of a vital, e.g. Mind Burst),
    # and propertyFlags (bit 0x200: interrupted by movement, the client's
    # Spell:IsMovingInterrupted after its remap; bit 0x40, which the client's
    # cast queue reads, kept as before; bits 0x10 and 0x1, which let the spell
    # be cast while another cast runs, Spell.CastMethod.cast_while_casting?).
    # Keep the damage interruption bit (0x8) and the persistent effect bit
    # (0x08000000) even when no other field selects the spell. Both are
    # present in the casting data used by the 1.2.10 release.
    # A Healing Hand's medkit 34519 needs its target below 100% health, which the
    # client checks before sending the cast (Zone.WoundedUnits). Retain rows with
    # a caster or target cast prerequisite, vital requirement, cost, cast-event
    # link or one of these flags.
    'Spell4Casting': {
        'source': 'Spell4.tbl',
        'output': 'Spell4Casting.json',
        'key': 'spell4casting',
        'transform': lambda records: transform_spell_casting(records),
        'compact': True
    },
    # Aura rules kept apart from spells.json (Spell.Auras, Spell.AuraEffects):
    # stack group and priority, the stealth change a cast makes, the class
    # mechanic's alternate spell (Spell Surge), the pet switch spell, the spell
    # group list (SpellForceRemove by group), the persistence prerequisites and
    # the shared cooldown ids (spellCoolDownId00-02, ModifySpellCooldown by
    # cooldown). Only rows with a value that differs from the default (stack group 2,
    # priority 100, zero).
    'Spell4Aura': {
        'source': 'Spell4.tbl',
        'output': 'Spell4Aura.json',
        'key': 'spell4aura',
        'transform': lambda records: [r for r in (spell4_aura(x) for x in records) if len(r) > 1],
        'compact': True
    },
    # Stack groups: cap and stacking type (Spell.Auras)
    'Spell4StackGroup.tbl': {
        'output': 'Spell4StackGroup.json',
        'key': 'spell4stackgroup',
        'transform': lambda records: records,
        'compact': True
    },
    # Caster state rules: each bit of conditionMask is a state (dead, in combat,
    # stealthed, ...), the same bit of conditionValue says whether it must hold.
    'Spell4Conditions.tbl': {
        'output': 'Spell4Conditions.json',
        'key': 'spell4conditions',
        'transform': lambda records: records,
        'compact': True
    },
    # Crowd-control states that block a cast: bit k of ccStateMask is CCState k.
    'Spell4CCConditions.tbl': {
        'output': 'Spell4CCConditions.json',
        'key': 'spell4ccconditions',
        'transform': lambda records: records,
        'compact': True
    },
    # Spell groups a spell belongs to (SpellForceRemove mode 1)
    'Spell4GroupList.tbl': {
        'output': 'Spell4GroupList.json',
        'key': 'spell4grouplist',
        'transform': lambda records: [
            {'ID': r['ID'], 'groups': [v for v in columns(r, 'spellGroupId', 'v')['v'] if v]}
            for r in records],
        'compact': True
    },
    # Multiphase spells (castMethod 8): each phase's delay after the previous
    # one and its flags; Spell4Effects.phaseFlags select the phases an effect runs in.
    'SpellPhase.tbl': {
        'output': 'SpellPhase.json',
        'key': 'spellphase',
        'transform': lambda records: records,
        'compact': True
    },
    'ItemStat.tbl': {
        'output': 'ItemStat.json',
        'key': 'itemstat',
        'transform': lambda records: [
            {'ID': r['ID'],
             'types': columns(r, 'itemStatTypeEnum', 'v')['v'],
             'data': columns(r, 'itemStatData', 'v')['v']} for r in records],
        'compact': True
    },
    # Faction tree and friendships (who may attack whom)
    'Faction2.tbl': {
        'output': 'Faction2.json',
        'key': 'faction2',
        # name/order feed the reputation window; flags: bit 0 = no reputation
        # tracking, bit 1 = label (header), bit 2 = top-level tab
        'transform': lambda records: [select_fields(r, ['ID', 'faction2IdParent', 'flags',
                                                        'localizedTextIdName', 'orderIndex']) for r in records],
        'compact': True
    },
    # Achievements: criteria rows, checklist bits and the category tree
    'Achievement.tbl': {
        'output': 'achievements.json',
        'key': 'achievement',
        'transform': lambda records: records
    },
    'AchievementChecklist.tbl': {
        'output': 'achievement_checklists.json',
        'key': 'achievementchecklist',
        'transform': lambda records: records
    },
    'AchievementCategory.tbl': {
        'output': 'achievement_categories.json',
        'key': 'achievementcategory',
        'transform': lambda records: records
    },
    # Titles (CharacterTitle: category, name/title text, activation spell, lifetime)
    'CharacterTitle.tbl': {
        'output': 'CharacterTitle.json',
        'key': 'charactertitle',
        'transform': lambda records: records,
        'compact': True
    },
    'CharacterTitleCategory.tbl': {
        'output': 'CharacterTitleCategory.json',
        'key': 'charactertitlecategory',
        'transform': lambda records: records,
        'compact': True
    },
    'Faction2Relationship.tbl': {
        'output': 'Faction2Relationship.json',
        'key': 'faction2relationship',
        'transform': lambda records: records,
        'compact': True
    },
    # Unit hit radius for telegraph hit tests; the walk and run speeds on land (creatures,
    # escorts) and the run speed in the air (a quest vehicle that flies its route)
    'Creature2ModelInfo.tbl': {
        'output': 'Creature2ModelInfo.json',
        'key': 'creature2modelinfo',
        'transform': lambda records: [select_fields(r, ['ID', 'hitRadius', 'walkLand', 'runLand', 'runAir']) for r in records],
        'compact': True
    },
    # The unit hit radius of a creature whose model info is 0 (the Combat Training Room pads, a
    # display with no Creature2ModelInfo row): Creature2DisplayInfo.hitRadius x scale.
    'Creature2DisplayInfo.tbl': {
        'output': 'Creature2DisplayInfo.json',
        'key': 'creature2displayinfo',
        'transform': lambda records: [select_fields(r, ['ID', 'hitRadius', 'scale']) for r in records],
        'compact': True
    },
    # A creature's model and clothes: Creature2.creature2DisplayGroupId and
    # creature2OutfitGroupId name groups; the entity packet carries one
    # Creature2DisplayInfo / Creature2OutfitInfo id of the group (by weight).
    # One record per group: ID = the group id, entries = [[info id, weight]].
    'Creature2DisplayGroupEntry.tbl': {
        'output': 'Creature2DisplayGroupEntry.json',
        'key': 'creature2displaygroupentry',
        'transform': lambda records: group_entries(records, 'creature2DisplayGroupId', 'creature2DisplayInfoId'),
        'compact': True
    },
    'Creature2OutfitGroupEntry.tbl': {
        'output': 'Creature2OutfitGroupEntry.json',
        'key': 'creature2outfitgroupentry',
        'transform': lambda records: group_entries(records, 'creature2OutfitGroupId', 'creature2OutfitInfoId'),
        'compact': True
    },
    # The item visuals of each Creature2OutfitInfo (see transform_outfit_infos): what a DisguiseOutfit (Spell4 effect 112,
    # dataBits00) puts on a player, as Fragment Zero's Space Helmet.
    'Creature2OutfitInfo.tbl': {
        'output': 'Creature2OutfitInfo.json',
        'key': 'creature2outfitinfo',
        'transform': lambda records: transform_outfit_infos(records),
        'compact': True
    },
    # Each creature model's auto-attack spell (see transform_creature_auto_attacks)
    'CreatureAutoAttacks': {
        'source': 'Creature2ModelInfo.tbl',
        'output': 'creature_auto_attacks.json',
        'key': 'creature_auto_attacks',
        'transform': lambda records: transform_creature_auto_attacks(records),
        'compact': True
    },
    # The same for each appearance (Creature2DisplayInfo): the attack of the model a creature
    # with no Creature2ModelInfo is drawn with (see transform_creature_display_attacks)
    'CreatureDisplayAttacks': {
        'source': 'Creature2DisplayInfo.tbl',
        'output': 'creature_display_attacks.json',
        'key': 'creature_display_attacks',
        'transform': lambda records: transform_creature_display_attacks(records),
        'compact': True
    },
    # The creatures mount spells summon (SummonMount effects), with what
    # NexusForever's MountEntity takes from other tables: the display info
    # (Creature2DisplayGroupEntry of the creature's display group) and the
    # creature's UnitVehicle (used when the effect names none).
    'MountCreatures': {
        'source': 'Spell4Effects.tbl',
        'output': 'mount_creatures.json',
        'key': 'mount_creatures',
        'transform': lambda records: transform_mount_creatures(records),
        'compact': True
    },
    # The creatures vanity pet spells summon (SummonVanityPet effects) and their display info.
    'VanityPetCreatures': {
        'source': 'Spell4Effects.tbl',
        'output': 'vanity_pet_creatures.json',
        'key': 'vanity_pet_creatures',
        'transform': lambda records: transform_vanity_pet_creatures(records),
        'compact': True
    },
    'Class.tbl': {
        'output': 'Class.json',
        'key': 'class',
        'transform': lambda records: records
    },
    'SpellLevel.tbl': {
        'output': 'SpellLevel.json',
        'key': 'spelllevel',
        'transform': lambda records: records
    },
    'Spell4Base.tbl': {
        'output': 'Spell4Base.json',
        'key': 'spell4base',
        'transform': lambda records: [select_fields(r, SPELL4BASE_FIELDS) for r in records],
        'compact': True
    },
    # How a spell is aimed (Spell4Base spell4TargetMechanicId): targetType and flags. The client
    # sends a spell whose targetType is 4 with the ground point the player placed
    # (ClientMoveToCast, ClientCastObjectiveAbility).
    'Spell4TargetMechanics.tbl': {
        'output': 'Spell4TargetMechanics.json',
        'key': 'spell4targetmechanics',
        'transform': lambda records: records,
        'compact': True
    },
    # A spell's client missiles (Spell4 spell4ClientMissileId00-05) and its missile speeds, kept
    # apart from spells.json; only rows with a missile or a speed, zero fields omitted. The client
    # times a missile spell's hits by its first missile (Spell.Missile).
    'Spell4Missile': {
        'source': 'Spell4.tbl',
        'output': 'Spell4Missile.json',
        'key': 'spell4missile',
        'transform': lambda records: [
            r for r in (sparse(select_fields(r, SPELL4_MISSILE_FIELDS)) for r in records) if len(r) > 1],
        'compact': True
    },
    # Which units an area spell takes (Spell4 spell4AoeTargetConstraintsId: an arc, a range, a
    # count and a selection order) and the prerequisites its units meet or are taken first for
    # (prerequisiteIdAoeTarget, prerequisiteIdAoePreferredTarget). Kept apart from spells.json, only
    # the rows that name one, zero fields omitted (Spell.AoeTargets).
    'Spell4AoeTarget': {
        'source': 'Spell4.tbl',
        'output': 'Spell4AoeTarget.json',
        'key': 'spell4aoetarget',
        'transform': lambda records: [
            r for r in (sparse(select_fields(r, SPELL4_AOE_TARGET_FIELDS)) for r in records)
            if len(r) > 1],
        'compact': True
    },
    'Spell4AoeTargetConstraints.tbl': {
        'output': 'Spell4AoeTargetConstraints.json',
        'key': 'spell4aoetargetconstraints',
        'transform': lambda records: records,
        'compact': True
    },
    # The cones of prerequisite type 108 (PositionalRequirement: angleCenter, angleRange, flags).
    'PositionalRequirement.tbl': {
        'output': 'PositionalRequirement.json',
        'key': 'positionalrequirement',
        'transform': lambda records: records,
        'compact': True
    },
    # A crowd-control state's numbers (CCStateSet dataBits07 names the row): the Tether's length
    # (dataFloat00) the client holds its own player to (Spell.Tether).
    # The bars a spell or the server shows (ServerShowActionBar's ActionBarShortcutSetId):
    # twelve shortcutTypeNN / objectIdNN pairs per set (6 and 10: a Spell4 id).
    'ActionBarShortcutSet.tbl': {
        'output': 'ActionBarShortcutSet.json',
        'key': 'actionbarshortcutset',
        'transform': lambda records: records,
        'compact': True
    },
    'CCStateAdditionalData.tbl': {
        'output': 'CCStateAdditionalData.json',
        'key': 'ccstateadditionaldata',
        'transform': lambda records: records,
        'compact': True
    },
    # The missiles a spell draws: when each is born (castStage, clientDelay, birthDuration), how
    # fast it flies (speedMps) and the animation event it waits for (modelEventIdDelayedBy).
    'Spell4ClientMissile.tbl': {
        'output': 'Spell4ClientMissile.json',
        'key': 'spell4clientmissile',
        'transform': lambda records: [
            sparse(select_fields(r, ['ID', 'missileType', 'castStage', 'originUnitEnum', 'targetFlags',
                                     'clientDelay', 'modelEventIdDelayedBy', 'flags', 'duration',
                                     'frequency', 'speedMps', 'accMpss', 'birthDuration', 'phaseFlags']))
            for r in records],
        'compact': True
    },
    # The client-side interactions (castMethod 5 windows: yes/no, keypad, tapping and memory
    # minigames): type, threshold, time limit (`duration`, ms), flags. Spell4Base
    # clientSideInteractionId names the row.
    'ClientSideInteraction.tbl': {
        'output': 'ClientSideInteraction.json',
        'key': 'clientsideinteraction',
        'transform': lambda records: records,
        'compact': True
    },
    # The emotes (/shout, /kneel, ...): the words that play them (`universalCommand00/01`, the
    # same in every language). A ClientEmote carries the Emotes id; a quest objective whose text
    # names an emote command ("Shout at ...", "Perform a /kneel before ...") is credited by it.
    'Emotes.tbl': {
        'output': 'Emotes.json',
        'key': 'emotes',
        'transform': lambda records: [
            select_fields(r, ['ID', 'universalCommand00', 'universalCommand01']) for r in records
        ],
        'compact': True
    },
    # The vehicles (Creature2 unitVehicleId): how many pilot, passenger and gunner seats a unit
    # has. The client offers to board a vehicle unit while one of its seats is free.
    'UnitVehicle.tbl': {
        'output': 'UnitVehicle.json',
        'key': 'unitvehicle',
        'transform': lambda records: [
            select_fields(r, ['ID', 'vehicleTypeEnum', 'numberPilots', 'numberPassengers',
                              'numberGunners', 'flags'])
            for r in records
        ],
        'compact': True
    },
    # Quests (NexusForever QuestInfo/XpManager/AssetManager): XP per level and
    # the quest reward formula inputs, and target groups for group objectives.
    'XpPerLevel.tbl': {
        'output': 'XpPerLevel.json',
        'key': 'xpperlevel',
        'transform': lambda records: records
    },
    # Limited Action Set progression (AMPs, ability tiers, specs): the Eldan
    # augmentations (AMPs) and their categories, the level each ability tier
    # needs, the prerequisites that unlock each LAS slot, and the per-tier
    # ability point costs of every multi-tier ability (Spell4.abilityPointCost).
    'EldanAugmentation.tbl': {
        'output': 'EldanAugmentation.json',
        'key': 'eldanaugmentation',
        'transform': lambda records: [
            select_fields(r, ['ID', 'displayRow', 'displayColumn', 'classId', 'powerCost',
                              'eldanAugmentationIdRequired', 'spell4IdAugment', 'item2IdUnlock',
                              'eldanAugmentationCategoryId', 'categoryTier',
                              'localizedTextIdTitle', 'localizedTextIdTooltip'])
            for r in records],
        'compact': True
    },
    'EldanAugmentationCategory.tbl': {
        'output': 'EldanAugmentationCategory.json',
        'key': 'eldanaugmentationcategory',
        'transform': lambda records: records,
        'compact': True
    },
    'Spell4TierRequirements.tbl': {
        'output': 'Spell4TierRequirements.json',
        'key': 'spell4tierrequirements',
        'transform': lambda records: records,
        'compact': True
    },
    'ActionSlotPrereq.tbl': {
        'output': 'ActionSlotPrereq.json',
        'key': 'actionslotprereq',
        'transform': lambda records: records,
        'compact': True
    },
    'AbilityTiers': {
        'source': 'Spell4.tbl',
        'output': 'AbilityTiers.json',
        'key': 'abilitytiers',
        'transform': lambda records: transform_ability_tiers(records),
        'compact': True
    },
    'Quest2Difficulty.tbl': {
        'output': 'Quest2Difficulty.json',
        'key': 'quest2difficulty',
        'transform': lambda records: records
    },
    'TargetGroup.tbl': {
        'output': 'TargetGroup.json',
        'key': 'targetgroup',
        'transform': lambda records: records,
        'compact': True
    },
    # Environmental hazards (the Everstar Grove's Radioactive Pool, 190): a meter, how fast it
    # fills, its thresholds and the spell each threshold runs (BezgelorWorld.Hazard).
    'Hazard.tbl': {
        'output': 'Hazard.json',
        'key': 'hazard',
        'transform': lambda records: records,
        'compact': True
    },
    # The client's quest direction arrows: a QuestObjective's questDirectionId names a
    # QuestDirection, a list of QuestDirectionEntry rows (a WorldLocation2 per WorldZone, from the
    # innermost zone out to the world). The first entry is the destination (BezgelorWorld.Quest.Info).
    'QuestDirection.tbl': {
        'output': 'QuestDirection.json',
        'key': 'questdirection',
        'transform': lambda records: records,
        'compact': True
    },
    'QuestDirectionEntry.tbl': {
        'output': 'QuestDirectionEntry.json',
        'key': 'questdirectionentry',
        'transform': lambda records: records,
        'compact': True
    },
    # Paths: XP per path level, and the targets of the kill / activate mission
    # types the server drives (PathMission objectId -> these rows).
    'PathLevel.tbl': {
        'output': 'PathLevel.json',
        'key': 'pathlevel',
        'transform': lambda records: records
    },
    'PathSoldierAssassinate.tbl': {
        'output': 'PathSoldierAssassinate.json',
        'key': 'pathsoldierassassinate',
        'transform': lambda records: records
    },
    'PathSoldierSWAT.tbl': {
        'output': 'PathSoldierSWAT.json',
        'key': 'pathsoldierswat',
        'transform': lambda records: records
    },
    'PathSoldierActivate.tbl': {
        'output': 'PathSoldierActivate.json',
        'key': 'pathsoldieractivate',
        'transform': lambda records: records
    },
    'PathExplorerActivate.tbl': {
        'output': 'PathExplorerActivate.json',
        'key': 'pathexploreractivate',
        'transform': lambda records: records
    },
    # The other path mission tables (holdouts, scans, explorer areas and hunts,
    # settler hubs and improvements): PathMission objectId -> these rows.
    'PathSoldierEvent.tbl': {
        'output': 'PathSoldierEvent.json',
        'key': 'pathsoldierevent',
        'transform': lambda records: records
    },
    'PathSoldierEventWave.tbl': {
        'output': 'PathSoldierEventWave.json',
        'key': 'pathsoldiereventwave',
        'transform': lambda records: records
    },
    'PathSoldierTowerDefense.tbl': {
        'output': 'PathSoldierTowerDefense.json',
        'key': 'pathsoldiertowerdefense',
        'transform': lambda records: records
    },
    'PathExplorerArea.tbl': {
        'output': 'PathExplorerArea.json',
        'key': 'pathexplorerarea',
        'transform': lambda records: records
    },
    'PathExplorerNode.tbl': {
        'output': 'PathExplorerNode.json',
        'key': 'pathexplorernode',
        'transform': lambda records: records,
        'compact': True
    },
    'PathExplorerScavengerHunt.tbl': {
        'output': 'PathExplorerScavengerHunt.json',
        'key': 'pathexplorerscavengerhunt',
        'transform': lambda records: records
    },
    'PathExplorerScavengerClue.tbl': {
        'output': 'PathExplorerScavengerClue.json',
        'key': 'pathexplorerscavengerclue',
        'transform': lambda records: records
    },
    'PathExplorerPowerMap.tbl': {
        'output': 'PathExplorerPowerMap.json',
        'key': 'pathexplorerpowermap',
        'transform': lambda records: records
    },
    'PathExplorerDoor.tbl': {
        'output': 'PathExplorerDoor.json',
        'key': 'pathexplorerdoor',
        'transform': lambda records: records
    },
    'PathExplorerDoorEntrance.tbl': {
        'output': 'PathExplorerDoorEntrance.json',
        'key': 'pathexplorerdoorentrance',
        'transform': lambda records: records
    },
    'PathScientistCreatureInfo.tbl': {
        'output': 'PathScientistCreatureInfo.json',
        'key': 'pathscientistcreatureinfo',
        'transform': lambda records: records
    },
    'PathScientistScanBotProfile.tbl': {
        'output': 'PathScientistScanBotProfile.json',
        'key': 'pathscientistscanbotprofile',
        'transform': lambda records: records
    },
    'PathScientistDatacubeDiscovery.tbl': {
        'output': 'PathScientistDatacubeDiscovery.json',
        'key': 'pathscientistdatacubediscovery',
        'transform': lambda records: records
    },
    'PathScientistFieldStudy.tbl': {
        'output': 'PathScientistFieldStudy.json',
        'key': 'pathscientistfieldstudy',
        'transform': lambda records: records
    },
    'PathScientistSpecimenSurvey.tbl': {
        'output': 'PathScientistSpecimenSurvey.json',
        'key': 'pathscientistspecimensurvey',
        'transform': lambda records: records
    },
    'PathScientistExperimentation.tbl': {
        'output': 'PathScientistExperimentation.json',
        'key': 'pathscientistexperimentation',
        'transform': lambda records: records
    },
    'PathScientistExperimentationPattern.tbl': {
        'output': 'PathScientistExperimentationPattern.json',
        'key': 'pathscientistexperimentationpattern',
        'transform': lambda records: records
    },
    'PathSettlerHub.tbl': {
        'output': 'PathSettlerHub.json',
        'key': 'pathsettlerhub',
        'transform': lambda records: records
    },
    'PathSettlerImprovementGroup.tbl': {
        'output': 'PathSettlerImprovementGroup.json',
        'key': 'pathsettlerimprovementgroup',
        'transform': lambda records: records,
        'compact': True
    },
    'PathSettlerImprovement.tbl': {
        'output': 'PathSettlerImprovement.json',
        'key': 'pathsettlerimprovement',
        'transform': lambda records: records,
        'compact': True
    },
    'PathSettlerInfrastructure.tbl': {
        'output': 'PathSettlerInfrastructure.json',
        'key': 'pathsettlerinfrastructure',
        'transform': lambda records: records
    },
    'PathSettlerMayor.tbl': {
        'output': 'PathSettlerMayor.json',
        'key': 'pathsettlermayor',
        'transform': lambda records: records
    },
    'PathSettlerSheriff.tbl': {
        'output': 'PathSettlerSheriff.json',
        'key': 'pathsettlersheriff',
        'transform': lambda records: records
    },
    # Lore and exploration (docs/research/2026-10-11-exploration.md): datacubes,
    # journals (volumes), tales, the per-zone completion goals, which creatures
    # are datacube objects, the Galactic Archive, tutorials and the zone map.
    'Datacube.tbl': {
        'output': 'Datacube.json',
        'key': 'datacube',
        # texts are the client's; the server needs type (0 datacube, 1 tale /
        # chronicle, 2 journal entry), zone, faction, unlockCount (parts of a tale)
        'transform': lambda records: [
            select_fields(r, ['ID', 'datacubeTypeEnum', 'localizedTextIdTitle', 'worldZoneId',
                              'unlockCount', 'datacubeFactionEnum', 'worldLocation2Id'])
            for r in records],
        'compact': True
    },
    'DatacubeVolume.tbl': {
        'output': 'DatacubeVolume.json',
        'key': 'datacubevolume',
        'transform': lambda records: [
            {'ID': r['ID'], 'localizedTextIdName': r['localizedTextIdName'],
             'datacubes': [v for v in columns(r, 'datacubeId', 'v')['v'] if v]}
            for r in records],
        'compact': True
    },
    'ZoneCompletion.tbl': {
        'output': 'ZoneCompletion.json',
        'key': 'zonecompletion',
        'transform': lambda records: records,
        'compact': True
    },
    # The creatures that are datacube / journal objects (Creature2.datacubeId,
    # datacubeVolumeId), with how the client activates them.
    'CreatureDatacubes': {
        'source': 'Creature2.tbl',
        'output': 'creature_datacubes.json',
        'key': 'creature_datacubes',
        'transform': lambda records: [
            {'ID': r['ID'], 'datacubeId': r['datacubeId'], 'datacubeVolumeId': r['datacubeVolumeId'],
             'spell4IdActivate': r['spell4IdActivate00'], 'activateSpellCastTime': r['activateSpellCastTime'],
             'description': r['description']}
            for r in records if r.get('datacubeId') or r.get('datacubeVolumeId')],
        'compact': True
    },
    'ArchiveArticle.tbl': {
        'output': 'ArchiveArticle.json',
        'key': 'archivearticle',
        'transform': lambda records: [
            {'ID': r['ID'], 'localizedTextIdTitle': r['localizedTextIdTitle'], 'worldZoneId': r['worldZoneId'],
             'characterTitleIdReward': r['characterTitleIdReward'], 'archiveArticleFlags': r['archiveArticleFlags'],
             'entries': [v for v in columns(r, 'archiveEntryId', 'v')['v']],
             'categories': [v for v in columns(r, 'archiveCategoryId', 'v')['v'] if v]}
            for r in records],
        'compact': True
    },
    'ArchiveEntry.tbl': {
        'output': 'ArchiveEntry.json',
        'key': 'archiveentry',
        'transform': lambda records: [
            select_fields(r, ['ID', 'localizedTextIdHeading', 'archiveEntryFlags', 'characterTitleIdReward'])
            for r in records],
        'compact': True
    },
    'ArchiveEntryUnlockRule.tbl': {
        'output': 'ArchiveEntryUnlockRule.json',
        'key': 'archiveentryunlockrule',
        'transform': lambda records: [
            {'ID': r['ID'], 'archiveEntryId': r['archiveEntryId'], 'rule': r['archiveEntryUnlockRuleEnum'],
             'flags': r['archiveEntryUnlockRuleFlags'],
             'objects': [v for v in columns(r, 'object', 'v')['v'] if v]}
            for r in records],
        'compact': True
    },
    'ArchiveLink.tbl': {
        'output': 'ArchiveLink.json',
        'key': 'archivelink',
        'transform': lambda records: records,
        'compact': True
    },
    'ArchiveCategory.tbl': {
        'output': 'ArchiveCategory.json',
        'key': 'archivecategory',
        'transform': lambda records: records,
        'compact': True
    },
    'Tutorial.tbl': {
        'output': 'Tutorial.json',
        'key': 'tutorial',
        'transform': lambda records: records,
        'compact': True
    },
    'TutorialPage.tbl': {
        'output': 'TutorialPage.json',
        'key': 'tutorialpage',
        'transform': lambda records: [
            select_fields(r, ['ID', 'tutorialId', 'page', 'localizedTextIdTitle']) for r in records],
        'compact': True
    },
    # Which tutorial the server sends on entering which WorldZone (see
    # transform_zone_tutorials: NexusForever reads this from a table that its
    # database repository does not ship).
    'ZoneTutorials': {
        'source': 'Tutorial.tbl',
        'output': 'zone_tutorials.json',
        'key': 'zone_tutorials',
        'transform': lambda records: transform_zone_tutorials(records),
        'compact': True
    },
    # The zone map (fog of war): zones, the hex groups explored by walking, and
    # which world each zone map belongs to.
    'MapZone.tbl': {
        'output': 'MapZone.json',
        'key': 'mapzone',
        'transform': lambda records: [
            select_fields(r, ['ID', 'localizedTextIdName', 'mapContinentId', 'folder', 'hexMinX', 'hexMinY',
                              'hexLimX', 'hexLimY', 'mapZoneIdParent', 'worldZoneId', 'flags'])
            for r in records],
        'compact': True
    },
    'MapZoneWorldJoin.tbl': {
        'output': 'MapZoneWorldJoin.json',
        'key': 'mapzoneworldjoin',
        'transform': lambda records: records,
        'compact': True
    },
    'MapZoneHexGroup.tbl': {
        'output': 'MapZoneHexGroup.json',
        'key': 'mapzonehexgroup',
        'transform': lambda records: records,
        'compact': True
    },
    'MapZoneHexGroupEntry.tbl': {
        'output': 'MapZoneHexGroupEntry.json',
        'key': 'mapzonehexgroupentry',
        'transform': lambda records: records,
        'compact': True
    },
    # Communicator calls that offer quests (NexusForever CommunicatorMessage):
    # the server accepts a quest without a giver when one of these delivers it.
    'CommunicatorMessages.tbl': {
        'output': 'CommunicatorMessages.json',
        'key': 'communicatormessages',
        'transform': lambda records: [sparse(r, keep=('ID',)) for r in records],
        'compact': True
    },
    # Public events (NexusForever PublicEventTemplate): the events, their
    # objectives, teams, votes, custom stats and the small objective tables.
    'PublicEvent.tbl': {
        'output': 'public_events.json',
        'key': 'publicevent',
        'transform': lambda records: records
    },
    'PublicEventObjective.tbl': {
        'output': 'public_event_objectives.json',
        'key': 'publiceventobjective',
        'transform': lambda records: [sparse(r, keep=('ID', 'publicEventId', 'count', 'publicEventTeamId')) for r in records],
        'compact': True
    },
    'PublicEventTeam.tbl': {
        'output': 'public_event_teams.json',
        'key': 'publiceventteam',
        'transform': lambda records: records
    },
    'PublicEventVote.tbl': {
        'output': 'public_event_votes.json',
        'key': 'publiceventvote',
        'transform': lambda records: records
    },
    'PublicEventDepot.tbl': {
        'output': 'public_event_depots.json',
        'key': 'publiceventdepot',
        'transform': lambda records: records
    },
    'PublicEventCustomStat.tbl': {
        'output': 'public_event_custom_stats.json',
        'key': 'publiceventcustomstat',
        'transform': lambda records: records
    },
    'PublicEventObjectiveBombDeployment.tbl': {
        'output': 'public_event_bomb_deployments.json',
        'key': 'publiceventobjectivebombdeployment',
        'transform': lambda records: records
    },
    'PublicEventObjectiveGatherResource.tbl': {
        'output': 'public_event_gather_resources.json',
        'key': 'publiceventobjectivegatherresource',
        'transform': lambda records: records
    },
    'PublicEventVirtualItemDepot.tbl': {
        'output': 'public_event_virtual_item_depots.json',
        'key': 'publiceventvirtualitemdepot',
        'transform': lambda records: records
    },
    'VirtualItem.tbl': {
        'output': 'virtual_items.json',
        'key': 'virtualitem',
        'transform': lambda records: records,
        'compact': True
    },
    # Challenges (no NexusForever counterpart): the challenges and their tier counts.
    'Challenge.tbl': {
        'output': 'challenges.json',
        'key': 'challenge',
        'transform': lambda records: records
    },
    'ChallengeTier.tbl': {
        'output': 'challenge_tiers.json',
        'key': 'challengetier',
        'transform': lambda records: records
    },
    # Raw dumps of one table, renamed to the name the server loads. They used
    # to be produced by hand with tbl_extractor.py and a rename; they are
    # config entries now so one run rebuilds them. `raw` writes whole rows unchanged; `split` divides the rows
    # into N contiguous parts named <base>_partN.json (Creature2 and Spline2Node
    # are split to keep each file under the size the repository accepts).
    'BindPoint.tbl': {
        'output': 'bind_points.json',
        'key': 'bindpoint',
        'raw': True
    },
    'CharacterCreation.tbl': {
        'output': 'CharacterCreation.json',
        'key': 'charactercreation',
        'raw': True
    },
    'CharacterCreationArmorSet.tbl': {
        'output': 'CharacterCreationArmorSet.json',
        'key': 'charactercreationarmorset',
        'raw': True
    },
    'CharacterCustomization.tbl': {
        'output': 'CharacterCustomization.json',
        'key': 'charactercustomization',
        'raw': True
    },
    # The stylist's prices (ClientCharacterAppearanceChange): the cost of each label and
    # value, and the faction a label belongs to.
    'CharacterCustomizationSelection.tbl': {
        'output': 'CharacterCustomizationSelection.json',
        'key': 'charactercustomizationselection',
        'raw': True
    },
    'CharacterCustomizationLabel.tbl': {
        'output': 'CharacterCustomizationLabel.json',
        'key': 'charactercustomizationlabel',
        'raw': True
    },
    'Creature2Affiliation.tbl': {
        'output': 'creature_affiliations.json',
        'key': 'creature2affiliation',
        'raw': True
    },
    'Creature2Parts': {
        'source': 'Creature2.tbl',
        'output': 'creatures',
        'key': 'creature2',
        'raw': True,
        'split': 4
    },
    'GossipEntry.tbl': {
        'output': 'gossip_entries.json',
        'key': 'gossipentry',
        'raw': True
    },
    'GossipSet.tbl': {
        'output': 'gossip_sets.json',
        'key': 'gossipset',
        'raw': True
    },
    'Item2Type.tbl': {
        'output': 'Item2Type.json',
        'key': 'item2type',
        'raw': True
    },
    'ItemDisplaySourceEntry.tbl': {
        'output': 'ItemDisplaySourceEntry.json',
        'key': 'itemdisplaysourceentry',
        'raw': True
    },
    'PathEpisode.tbl': {
        'output': 'path_episodes.json',
        'key': 'pathepisode',
        'raw': True
    },
    'PathMission.tbl': {
        'output': 'path_missions.json',
        'key': 'pathmission',
        'raw': True
    },
    'PathReward.tbl': {
        'output': 'path_rewards.json',
        'key': 'pathreward',
        'raw': True
    },
    'Prerequisite.tbl': {
        'output': 'prerequisites.json',
        'key': 'prerequisite',
        'raw': True
    },
    'QuestCategory.tbl': {
        'output': 'quest_categories.json',
        'key': 'questcategory',
        'raw': True
    },
    'QuestHub.tbl': {
        'output': 'quest_hubs.json',
        'key': 'questhub',
        'raw': True
    },
    'QuestObjective.tbl': {
        'output': 'quest_objectives.json',
        'key': 'questobjective',
        'raw': True
    },
    'Quest2Reward.tbl': {
        'output': 'quest_rewards.json',
        'key': 'quest2reward',
        'raw': True
    },
    'Quest2.tbl': {
        'output': 'quests.json',
        'key': 'quest2',
        'raw': True
    },
    'Spline2.tbl': {
        'output': 'Spline2.json',
        'key': 'spline2',
        'raw': True
    },
    'Spline2NodeParts': {
        'source': 'Spline2Node.tbl',
        'output': 'Spline2Node',
        'key': 'spline2node',
        'raw': True,
        'split': 4
    },
    'WorldLocation2.tbl': {
        'output': 'world_locations.json',
        'key': 'worldlocation2',
        'raw': True
    },
}

# Spell4Base columns the server uses (the full table is ~45k rows x 42 columns).
SPELL4BASE_FIELDS = [
    'ID', 'localizedTextIdName', 'spell4HitResultId', 'spell4TargetMechanicId',
    'spell4TargetAngleId', 'spell4PrerequisiteId', 'spell4ValidTargetId',
    'parameterAEAngle', 'parameterAEMaxAngle', 'parameterAEDistance', 'parameterAEMaxDistance',
    'spell4BaseIdPrerequisiteSpell', 'spell4SpellTypesIdSpellType', 'castMethod', 'school',
    'spellClass', 'weaponSlot', 'castBarType', 'classIdPlayer', 'targetingFlags', 'telegraphFlagsEnum',
    'clientSideInteractionId',
    # The invisible unit a ground-targeted cast is aimed at (Creature2 "Invisible Unit for Field
    # Spell Visuals"), spawned at the point as the cast's primary target (Spell.FieldUnit).
    'creature2IdPositionalAoe',
]


def sparse(record: dict, keep=('ID',)) -> dict:
    """Drop zero/empty values (except `keep` keys) to shrink large, mostly-zero tables."""
    return {k: v for k, v in record.items() if k in keep or v not in (0, 0.0, '', False)}


def columns(record: dict, prefix: str, name: str) -> dict:
    """Collapse numbered columns (prefix00, prefix01, ...) into one list, in order."""
    keys = sorted((k for k in record if k.startswith(prefix)), key=lambda k: int(k[len(prefix):]))
    return {'ID': record['ID'], name: [record[k] for k in keys]}


def group_entries(records: list, group_field: str, info_field: str) -> list:
    """Group rows of a Creature2*GroupEntry table: one record per group id,
    `entries` = [[info id, weight], ...] in row order (rows with info 0 skipped)."""
    groups = {}
    for r in sorted(records, key=lambda r: r.get('ID', r.get('id', 0))):
        if r.get(info_field):
            groups.setdefault(r[group_field], []).append([r[info_field], r.get('weight', 1)])
    return [{'ID': g, 'entries': e} for g, e in sorted(groups.items())]


def transform_outfit_infos(records: list) -> list:
    """Creature2OutfitInfo rows as item visuals: [{'ID', 'visuals': [[itemSlotId, itemDisplayId, itemColorSetId], ...]}], the slot
    from ItemDisplay.item2TypeId -> Item2Type.itemSlotId (a display without a slot is left out). 9286, the shiphand Space Helmet:
    [[3, 3038, 0]] (ArmorHead, AMR_Helm_ShipHand_Bubble_Head)."""
    displays = {d['ID']: d for d in TblExtractor(str(TBL_DIR / 'ItemDisplay.tbl')).extract()}
    slots = {t['ID']: t['itemSlotId'] for t in TblExtractor(str(TBL_DIR / 'Item2Type.tbl')).extract()}
    out = []
    for r in sorted(records, key=lambda r: r['ID']):
        visuals = []
        for n in range(6):
            display = r.get('itemDisplayId%02d' % n) or 0
            slot = slots.get((displays.get(display) or {}).get('item2TypeId') or 0) or 0
            if display and slot:
                visuals.append([slot, display, r.get('itemColorSetId%02d' % n) or 0])
        if visuals:
            out.append({'ID': r['ID'], 'visuals': visuals})
    return out


def transform_creature_overrides(records: list) -> list:
    """Creature2OverrideProperties rows grouped by creature: [{'ID': creature2Id, 'properties': [[id, value], ...]}]."""
    by_creature = {}
    for r in records:
        by_creature.setdefault(r['creature2Id'], {})[r['unitPropertyIndex']] = r['unitPropertyValue']
    return [{'ID': cid, 'properties': [[p, v] for p, v in sorted(props.items())]}
            for cid, props in sorted(by_creature.items())]


def select_fields(record: dict, fields: list) -> dict:
    return {f: record[f] for f in fields if f in record}


SPELL4_AURA_FIELDS = ['spell4StackGroupId', 'stackPriority', 'spellCastStealthChange',
                      'spell4IdMechanicAlternateSpell', 'spell4IdPetSwitch', 'spell4GroupListId',
                      'prerequisiteIdCasterPersistence', 'prerequisiteIdTargetPersistence', 'uiFlags',
                      'spellCoolDownId00', 'spellCoolDownId01', 'spellCoolDownId02']


SPELL4_AOE_TARGET_FIELDS = ['ID', 'spell4AoeTargetConstraintsId', 'prerequisiteIdAoeTarget',
                            'prerequisiteIdAoePreferredTarget']


SPELL4_MISSILE_FIELDS = ['ID', 'missileSpeed', 'minMissileSpeed'] + [
    'spell4ClientMissileId%02d' % i for i in range(6)]


def spell4_aura(record: dict) -> dict:
    """A Spell4's aura rules (Spell4Aura.json): fields that differ from the defaults."""
    defaults = {'spell4StackGroupId': 2, 'stackPriority': 100}
    out = {'ID': record['ID']}
    for f in SPELL4_AURA_FIELDS:
        v = record.get(f, 0)
        if v and v != defaults.get(f):
            out[f] = v
    if (
        any(record.get(f"spellCoolDownId0{i}") for i in range(3))
        or (record.get("spellCoolDown") or 0) > 0
    ):
        # False is known untagged. An omitted flag means an older export.
        out["sharedCooldownUsesReduction"] = any(
            record.get(f"spell4TagId0{i}") in (1, 2, 7) for i in range(5)
        )
    return out


def should_include_creature(record: dict) -> bool:
    """Filter creatures to include."""
    # Include creatures with valid IDs
    return record.get('ID', 0) > 0


def transform_creature(record: dict) -> dict:
    """Transform creature record to Bezgelor format.

    Actual fields from Creature2.tbl:
    - ID, CreationTypeEnum, description, localizedTextIdName
    - creature2AoiSizeEnum, unitRaceId, creature2DifficultyId
    - creature2ArcheTypeId, creature2TierId, creature2ModelInfoId
    - creature2DisplayGroupId, creature2OutfitGroupId
    - prerequisiteIdVisibility, modelScale, spell4IdActivate00-03
    """
    return {
        'id': record.get('ID', 0),
        'name_text_id': record.get('localizedTextIdName', 0),
        'description': record.get('description', ''),
        'race_id': record.get('unitRaceId', 0),
        'difficulty_id': record.get('creature2DifficultyId', 0),
        'archetype_id': record.get('creature2ArcheTypeId', 0),
        'tier_id': record.get('creature2TierId', 0),
        'model_info_id': record.get('creature2ModelInfoId', 0),
        'display_group_id': record.get('creature2DisplayGroupId', 0),
        'outfit_group_id': record.get('creature2OutfitGroupId', 0),
        'model_scale': record.get('modelScale', 1.0),
        'creation_type': record.get('CreationTypeEnum', 0),
        'aoi_size': record.get('creature2AoiSizeEnum', 0),
        'spells': [
            record.get('spell4IdActivate00', 0),
            record.get('spell4IdActivate01', 0),
            record.get('spell4IdActivate02', 0),
            record.get('spell4IdActivate03', 0),
        ],
    }


def should_include_zone(record: dict) -> bool:
    """Filter zones to include."""
    return record.get('ID', 0) > 0


def transform_zone(record: dict) -> dict:
    """Transform zone record to Bezgelor format.

    Actual fields from WorldZone.tbl:
    - ID, localizedTextIdName, parentZoneId, allowAccess
    - color, soundZoneKitId, worldLocation2IdExit, flags
    - zonePvpRulesEnum, rewardRotationContentId
    """
    return {
        'id': record.get('ID', 0),
        'name_text_id': record.get('localizedTextIdName', 0),
        'parent_zone_id': record.get('parentZoneId', 0) or None,
        'allow_access': record.get('allowAccess', True),
        'color': record.get('color', 0),
        'sound_zone_kit_id': record.get('soundZoneKitId', 0),
        'exit_location_id': record.get('worldLocation2IdExit', 0),
        'flags': record.get('flags', 0),
        'pvp_rules': record.get('zonePvpRulesEnum', 0),
        'reward_rotation_id': record.get('rewardRotationContentId', 0),
    }


# The tutorial the server sends when the player enters a WorldZone.
#
# NexusForever (AssetManager.GetTutorialIdForZone) reads rows of its World
# database `tutorial` table with Type 29 and TriggerId = WorldZone id; its
# database repository does not ship that table. In the client's Tutorial.tbl
# the zone tutorials are exactly the category 29 rows ("Zones"; 59 of them),
# and each one's first page is titled "Welcome to <zone name>". So the mapping
# is rebuilt by matching that name to WorldZone names (WorldZone.tbl and the
# English text table, texts.json): every WorldZone with that exact name
# triggers the tutorial. A "(Dominion)" / "(Exile)" suffix limits it to that
# faction (1 Exile, 2 Dominion; 0 both). Tutorials that name no zone ("Arcterra
# - Enemies", an empty title) or whose zone has no WorldZone of that name have
# an empty `zones` list and trigger nowhere.
def transform_zone_tutorials(records: list) -> list:
    import re
    texts = json.load(open(TEXTS_PATH, encoding='utf-8'))['texts']
    by_name = {}
    for z in TblExtractor(str(TBL_DIR / 'WorldZone.tbl')).extract():
        name = texts.get(str(z['localizedTextIdName']), '').strip().lower()
        if name:
            by_name.setdefault(name, []).append(z['ID'])
    first_page = {}
    for p in TblExtractor(str(TBL_DIR / 'TutorialPage.tbl')).extract():
        if p['tutorialId'] not in first_page or p['page'] < first_page[p['tutorialId']]['page']:
            first_page[p['tutorialId']] = p
    out = []
    for t in records:
        if t.get('tutorialCategoryEnum') != 29:
            continue
        page = first_page.get(t['ID'])
        title = texts.get(str(page['localizedTextIdTitle']), '') if page else ''
        m = re.match(r'Welcome to (?:the )?(.*?)\s*(\((Dominion|Exile)\))?$', title)
        faction = {'Exile': 1, 'Dominion': 2}.get(m.group(3), 0) if m else 0
        zones = by_name.get(m.group(1).strip().lower(), []) if m else []
        out.append({'ID': t['ID'], 'title': title, 'faction': faction, 'zones': zones})
    return out


# Set by main(): transforms that join other tables read them from here.
TBL_DIR = None

# Set by main(): where texts.json is read (transform_zone_tutorials joins zone
# names with the English text table). Defaults to the committed data directory.
TEXTS_PATH = Path(__file__).parent / '../../apps/bezgelor_data/priv/data/texts.json'

# Creature model folders whose attacks have another name in the spell
# descriptions: spelled differently, or called what the creatures are called.
# The pairs from 'vulcarrion' to 'imperiumwarbot' are named by the archived
# ability lists of some creatures with the model (creature_abilities.json), and
# the model they are drawn with has an animation for it (ModelEvents.json).
AUTO_ATTACK_FAMILY_ALIASES = {
    'skeetch': 'skeech', 'skeetchhag': 'skeech', 'girok': 'girrok', 'snolug': 'snoglug',
    'skugs': 'skug', 'falkrin': 'falkrinmale', 'eeklu': 'eeklu', 'jellbolli': 'jelibolli',
    'nerrid': 'nerid', 'harvestingworm': 'harvestworm', 'cragwolf': 'canimid',
    'vulcarrion': 'gribbonvulcarrion', 'treeelemental': 'stumpkin', 'krocorus': 'walatusk',
    'longsnout': 'longfishpiranhasunfishshellark', 'piranha': 'longfishpiranhasunfishshellark',
    'sunfish': 'longfishpiranhasunfishshellark', 'raptaruk': 'ravenok', 'meomoth': 'mammodin',
    'agressorbot': 'aggressor', 'eldanprotectorbot': 'eldanprotector',
    'eldanaugmentorbot': 'eldanaugmentor', 'fluxcreature': 'fraz', 'fluxcritter': 'frizlet',
    'gorgonoth': 'gorganoth', 'imperiumwarbot': 'warbot',
    # The female Falkrin: the attack's name and the animation; the archived
    # lists of female Falkrin name the shared 2H Staff (65849, 65995) instead.
    'falkrinf': 'falkrinfemale',
}

# Fallbacks for models without a family match: creature models get the shared
# humanoid claws, character (humanoid NPC) models the shared one-handed sword.
FALLBACK_AUTO_ATTACK = 2605
HUMANOID_AUTO_ATTACK = 5960
# The shared "[AUTO-ATTACK](ct) Humanoid Shared <weapon>" attacks, for a family
# whose own spells deal no damage, by the weapon its spell names (first match).
SHARED_WEAPON_AUTO_ATTACKS = (
    (r'Unarmed|Gloves', 5649),
    (r'\b1H', 5960),
    (r'\b2H', 32867),
    (r'Pistol', 27545),
    (r'Rifle', 2764),
    (r'Claw', 2605),
)
# Asset folders of models that are characters (humanoid NPCs).
HUMANOID_ASSET_FOLDERS = ('', 'npc', 'character')
# Asset folders of models that are combatants at all; the rest (Prop, FX,
# Structure, Icon, Item, Terrain...) are objects that never attack.
COMBATANT_ASSET_FOLDERS = ('creature', 'mount') + HUMANOID_ASSET_FOLDERS
# The model the client draws nothing for (Art\NPC\InvisibleMan\InvisibleMan.m3,
# 25 Creature2ModelInfo rows, 1,530 Creature2 rows): units that exist to place
# a spell or a facility ("M1058 - Invis Rock Fall Unit- Crimson Isle",
# "Invisible Airstrike Location - Deradune", "Facility Unit - Task Node",
# "Invisible Unit for Field Spell Visuals"). It sits in the NPC folder, but it is no
# character with a sword: what such a unit does is a spell of its own (the rock
# fall unit's "M1058 - Rock Fall - Crimson Isle", Spell4 40355 and its damage
# 30852), which a script casts. It gets no auto-attack (an object), so it never
# swings at or aggroes on a passer-by; a scripted unit still fights as its
# script says (Zone.Creatures.enter_combat/4).
INVISIBLE_MODEL_ASSETS = ('art\\npc\\invisibleman\\invisibleman.m3',)


SPELL_EFFECT_SUMMON_MOUNT = 0x24
# SummonVehicle: the same layout (dataBits00 Creature2, dataBits01 UnitVehicle); a quest unit's
# activate spell uses it for the ride it hands out (Storm the Gates' Rocket Bike, 22404).
SPELL_EFFECT_SUMMON_VEHICLE = 0x06


SPELL_EFFECT_GIVE_SCHEMATIC = 0x26


def transform_schematics(records: list) -> list:
    taught = {e['dataBits00'] for e in TblExtractor(str(TBL_DIR / 'Spell4Effects.tbl')).extract()
              if e['effectType'] == SPELL_EFFECT_GIVE_SCHEMATIC}
    return [dict(r, taughtBySpell=r['ID'] in taught) for r in records]


def transform_mount_creatures(effects: list) -> list:
    """
    One row per creature a SummonMount effect (dataBits00) summons: its
    display info (NexusForever MountEntity.Initialise: the
    Creature2DisplayGroupEntry of the creature's display group; 0 when the
    group has no single entry, where NexusForever's SingleOrDefault finds
    none) and its unitVehicleId.
    """
    wanted = {e['dataBits00'] for e in effects
              if e['effectType'] in (SPELL_EFFECT_SUMMON_MOUNT, SPELL_EFFECT_SUMMON_VEHICLE)}
    creatures = {c['ID']: c for c in TblExtractor(str(TBL_DIR / 'Creature2.tbl')).extract()
                 if c['ID'] in wanted}
    groups = {}
    for entry in TblExtractor(str(TBL_DIR / 'Creature2DisplayGroupEntry.tbl')).extract():
        groups.setdefault(entry['creature2DisplayGroupId'], []).append(entry['creature2DisplayInfoId'])
    out = []
    for creature_id in sorted(wanted):
        creature = creatures.get(creature_id)
        if creature is None:
            continue
        infos = groups.get(creature['creature2DisplayGroupId'], [])
        out.append({
            'ID': creature_id,
            'displayInfo': infos[0] if len(infos) == 1 else 0,
            'unitVehicleId': creature['unitVehicleId'],
        })
    return out


SPELL_EFFECT_SUMMON_VANITY_PET = 0x89


def transform_vanity_pet_creatures(effects: list) -> list:
    """
    One row per creature a SummonVanityPet effect (dataBits00) summons: its
    display info (NexusForever PetEntity.Initialise: the
    Creature2DisplayGroupEntry of the creature's display group; 0 when the
    group has no single entry).
    """
    wanted = {e['dataBits00'] for e in effects if e['effectType'] == SPELL_EFFECT_SUMMON_VANITY_PET}
    creatures = {c['ID']: c for c in TblExtractor(str(TBL_DIR / 'Creature2.tbl')).extract()
                 if c['ID'] in wanted}
    groups = {}
    for entry in TblExtractor(str(TBL_DIR / 'Creature2DisplayGroupEntry.tbl')).extract():
        groups.setdefault(entry['creature2DisplayGroupId'], []).append(entry['creature2DisplayInfoId'])
    out = []
    for creature_id in sorted(wanted):
        creature = creatures.get(creature_id)
        if creature is None:
            continue
        infos = groups.get(creature['creature2DisplayGroupId'], [])
        out.append({'ID': creature_id, 'displayInfo': infos[0] if len(infos) == 1 else 0})
    return out


def transform_creature_auto_attacks(records: list) -> list:
    """
    The auto-attack spell of each Creature2ModelInfo (creature model). Which
    spells a creature casts is server-side data the client tables don't have
    (NexusForever has none either). Every creature family has auto-attack
    spells named after it, e.g. "[AUTO-ATTACK](ct) Yeti - Auto-Attack #1"
    (33251) or "Yeti Unarmed - Auto-Attack #1" (7935), and a model's family is
    its asset folder (Art\\Creature\\Yeti\\Yeti.M3). This joins the two:
    #1 attacks only, deprecated/test/quest spells excluded, the standardized
    "(ct)" spells preferred, then the lowest id; a family's variants
    ("Ikthian Claws") count when the family itself has none. A variant with a
    folder and an attack of its own (Skugs\\SkugQueen_01, "Skug Queen") takes
    that one, not its family's. Unmatched
    creature models get FALLBACK_AUTO_ATTACK, character models (humanoid NPCs)
    HUMANOID_AUTO_ATTACK, and objects (props, effects...) and the invisible
    model (INVISIBLE_MODEL_ASSETS) 0: they never attack.

    A spell whose damage effects carry no value (no parameters and no base:
    the client's EffectValue gives 0) is no attack. Some families have only
    such rows (Moodie, Grund, Kurg, Oghra, Osun, Pell...; the Darkloam Moodies
    hit for 0, owner reports 55 and 56): a damaging family spell is preferred,
    and a family with none takes the shared "(ct)" attack of the weapon its
    spell names (SHARED_WEAPON_AUTO_ATTACKS), else FALLBACK_AUTO_ATTACK.
    """
    import re

    def norm(text):
        return re.sub(r'[^a-z]', '', text.lower())

    excluded = re.compile(r'DEPRECAT|DELETE|DEPR_|\[OLD|TEST|One-Off|No Damage|Quest|\bQ\d', re.I)
    spells = TblExtractor(str(TBL_DIR / 'Spell4.tbl')).extract()
    damaging = damaging_spells()
    index = {}
    for spell in spells:
        description = spell['description']
        if not re.search(r'auto.?attack\s*#?\s*1\b', description, re.I) or excluded.search(description):
            continue
        name = re.sub(r'^\[[^\]]*\](\([^)]*\))?\s*', '', description)
        head = re.split(r'\s+-\s+|\s+Unarmed|\s+1H|\s+2H|\s+\(', name)[0]
        key = norm(head.split('_')[0])
        if re.search(r'\bBoss\b', description, re.I) and 'boss' not in key:
            # A boss's own attack ("Grund 2H - Redmoon Boss ..."), not its family's.
            continue
        rank = (0 if spell['ID'] in damaging else 1, 0 if '(ct)' in description else 1, spell['ID'])
        if key and (key not in index or rank < index[key][0]):
            index[key] = (rank, spell['ID'], description)

    out = []
    for record in records:
        parts = record.get('assetPath', '').replace('/', '\\').split('\\')
        folder = parts[1].lower() if len(parts) > 2 else ''
        if '\\'.join(parts).lower() in INVISIBLE_MODEL_ASSETS:
            # The invisible model: a spell's or a facility's unit, never a swordsman.
            out.append({'ID': record['ID'], 'family': 'invisible', 'spell4Id': 0, 'matched': False})
            continue
        if folder not in COMBATANT_ASSET_FOLDERS:
            # An object (prop, effect, structure...): never attacks.
            out.append({'ID': record['ID'], 'family': folder, 'spell4Id': 0, 'matched': False})
            continue
        if folder in HUMANOID_ASSET_FOLDERS:
            out.append({'ID': record['ID'], 'family': 'humanoid',
                        'spell4Id': HUMANOID_AUTO_ATTACK, 'matched': False})
            continue
        family = norm(parts[2]) if len(parts) > 3 else ''
        family = AUTO_ATTACK_FAMILY_ALIASES.get(family, family)
        variant = norm(parts[3]) if len(parts) > 4 else ''
        variant = AUTO_ATTACK_FAMILY_ALIASES.get(variant, variant)
        # The variant's own, the family's, else another variant's ("Ikthian Claws" for Ikthian).
        match = index.get(variant) or index.get(family) or min(
            (v for k, v in index.items() if len(family) >= 4 and k.startswith(family)),
            default=None)
        if match is not None and match[1] not in damaging:
            # The family's spells deal nothing: the shared attack of its weapon.
            out.append({
                'ID': record['ID'],
                'family': parts[2] if len(parts) > 3 else folder,
                'spell4Id': shared_weapon_auto_attack(match[2]),
                'matched': False,
            })
            continue
        out.append({
            'ID': record['ID'],
            'family': parts[2] if len(parts) > 3 else folder,
            'spell4Id': match[1] if match else FALLBACK_AUTO_ATTACK,
            'matched': match is not None,
        })
    return out


def transform_creature_display_attacks(records: list) -> list:
    """
    The auto-attack spell of each Creature2DisplayInfo, for the creatures whose
    Creature2 row names no Creature2ModelInfo (19,182 rows). The client draws
    them from their display: Creature2.creature2DisplayGroupId ->
    Creature2DisplayGroupEntry -> Creature2DisplayInfo, whose model is its
    assetPath, or its Race's male or female model when it names none (as
    model_events.py resolves it). The attack is that model's, by
    transform_creature_auto_attacks' rule. A display with no model gets 0.
    """
    races = {r['ID']: r for r in TblExtractor(str(TBL_DIR / 'Race.tbl')).extract()}
    models, unresolved = [], set()
    for display in records:
        path = display.get('assetPath', '')
        if not path:
            race = races.get(display.get('raceId'))
            if race:
                path = race['femaleAssetPath' if display.get('sex') == 1 else 'maleAssetPath']
        if not path:
            unresolved.add(display['ID'])
        models.append({'ID': display['ID'], 'assetPath': path})
    return [{'ID': r['ID'], 'family': r['family'],
             'spell4Id': 0 if r['ID'] in unresolved else r['spell4Id']}
            for r in transform_creature_auto_attacks(models)]


# SpellEffectTypes that deal damage: Transference, Damage,
# DistanceDependentDamage, DistributedDamage.
DAMAGE_EFFECT_TYPES = (0x05, 0x08, 0x0C, 0x21)


# SpellEffectParameterTypes of the primary stats, Grit, Assault and Support Power.
STAT_PARAMETER_TYPES = (1, 2, 3, 4, 5, 11, 12, 13)


def damaging_spells() -> set:
    """
    Spell4 ids with a damage effect that scales with its caster's stats (a
    stat parameter), as the standard creature attacks do (0.55 and 0.8 of
    Brutality and Assault Power). The client's EffectValue
    (DamageCalculator.base_value/3) gives a damage effect without parameters
    or a base 0; a flat base alone (Osun Form's 1000) doesn't follow the
    creature's level.
    """
    out = set()
    for e in TblExtractor(str(TBL_DIR / 'Spell4Effects.tbl')).extract():
        if e['effectType'] in DAMAGE_EFFECT_TYPES and any(
                e.get(f'parameterType0{i}') in STAT_PARAMETER_TYPES for i in range(4)):
            out.add(e['spellId'])
    return out


def shared_weapon_auto_attack(description: str) -> int:
    """The shared "(ct)" auto-attack of the weapon a family spell's description names."""
    import re
    for pattern, spell4_id in SHARED_WEAPON_AUTO_ATTACKS:
        if re.search(pattern, description, re.I):
            return spell4_id
    return FALLBACK_AUTO_ATTACK


# A route's spline starts and ends within this distance of its two taxi nodes.
TAXI_SPLINE_MAX_DISTANCE = 60.0


def transform_taxi_routes(records: list) -> list:
    """
    TaxiRoute rows (ID, taxiNodeIdSource, taxiNodeIdDestination, price) plus
    `spline2Id`: the Spline2 a flight along the route follows, 0 when none.

    No table links a route to its spline (the server knew; the client only
    has GenericError EmbarkNoSplineForTaxi). But every same-world route has a
    dedicated Catmull-Rom spline in its world whose travelled section
    (nodes[1] .. nodes[n-2]; nodes[0] and nodes[n-1] are control points)
    starts within ~25 units of the source node's WorldLocation2 and ends
    within ~25 of the destination's. The match is the spline minimizing the
    two distances, each at most TAXI_SPLINE_MAX_DISTANCE. Cross-world routes
    get 0.
    """
    import math

    nodes = {r['ID']: r for r in TblExtractor(str(TBL_DIR / 'TaxiNode.tbl')).extract()}
    locations = {r['ID']: r for r in TblExtractor(str(TBL_DIR / 'WorldLocation2.tbl')).extract()}
    splines = {r['ID']: r for r in TblExtractor(str(TBL_DIR / 'Spline2.tbl')).extract()}
    points = {}
    for n in TblExtractor(str(TBL_DIR / 'Spline2Node.tbl')).extract():
        points.setdefault(n['splineId'], []).append(n)

    ends_by_world = {}
    for spline_id, ns in points.items():
        if len(ns) < 4 or spline_id not in splines:
            continue
        ns.sort(key=lambda n: n['ordinal'])
        first, last = ns[1], ns[-2]
        ends_by_world.setdefault(splines[spline_id]['worldId'], []).append((
            spline_id,
            (first['position0'], first['position1'], first['position2']),
            (last['position0'], last['position1'], last['position2'])))

    def location(node_id):
        node = nodes.get(node_id)
        loc = node and locations.get(node['worldLocation2Id'])
        return loc and (loc['worldId'], (loc['position0'], loc['position1'], loc['position2']))

    out = []
    matched = 0
    for record in records:
        spline2_id = 0
        a, b = location(record['taxiNodeIdSource']), location(record['taxiNodeIdDestination'])
        if a and b and a[0] == b[0]:
            best = None
            for spline_id, start, end in ends_by_world.get(a[0], []):
                d0, d1 = math.dist(start, a[1]), math.dist(end, b[1])
                if d0 <= TAXI_SPLINE_MAX_DISTANCE and d1 <= TAXI_SPLINE_MAX_DISTANCE:
                    if best is None or d0 + d1 < best[0]:
                        best = (d0 + d1, spline_id)
            if best:
                spline2_id = best[1]
                matched += 1
        out.append({**record, 'spline2Id': spline2_id})
    print(f"  Taxi routes with a spline: {matched}/{len(records)}")
    return out


def transform_spell_casting(records: list) -> list:
    fields = ['ID', 'innateCostType0', 'innateCostType1', 'innateCost0', 'innateCost1',
              'innateCostEMMId0', 'innateCostEMMId1', 'propertyFlags',
              'prerequisiteIdCasterCast', 'prerequisiteIdTargetCast',
              'targetBeginInnateRequirement', 'targetBeginInnateRequirementValue',
              'targetBeginInnateRequirementEval']
    event_slots = [
        (f'spell4IdCastEvent{i:02}', f'castEventConditionEnum{i:02}', f'castEventTargetFlags{i:02}')
        for i in range(4)
    ]
    rows = []

    for record in records:
        # Keep each populated slot with its original index and metadata, including zeros.
        cast_events = {
            field: record.get(field, 0)
            for slot in event_slots if record.get(slot[0])
            for field in slot
        }
        has_vital_requirement = (record.get('casterInnateRequirement0')
                                 or record.get('casterInnateRequirement1'))
        has_casting_data = (has_vital_requirement or record.get('innateCostType0')
                            or record.get('innateCostType1') or (record.get('propertyFlags', 0) & 0x08000259)
                            or record.get('prerequisiteIdCasterCast') or record.get('prerequisiteIdTargetCast')
                            or record.get('targetBeginInnateRequirement'))
        if not (has_casting_data or cast_events):
            continue

        # An event alone must not change which existing casting rules are exported.
        row = sparse(select_fields(record, fields)) if has_casting_data else {'ID': record.get('ID', 0)}
        row.update(cast_events)
        if has_vital_requirement:
            # An explicit zero means there is no waiver. Older exports did not
            # record the prerequisite at all, so they keep the old vital checks.
            row['prerequisiteIdCasterCast'] = record.get('prerequisiteIdCasterCast', 0)
        rows.append(row)

    return rows


def transform_spell(record: dict) -> dict:
    """Transform spell record to Bezgelor format.

    Actual fields from Spell4.tbl:
    - ID, description, spell4BaseIdBaseSpell, tierIndex
    - ravelInstanceId, castTime, spellDuration, spellCoolDown
    - targetMinRange, targetMaxRange, and many more
    """
    return {
        'id': record.get('ID', 0),
        'description': record.get('description', ''),
        'base_spell_id': record.get('spell4BaseIdBaseSpell', 0),
        'tier_index': record.get('tierIndex', 1),
        'cast_time': record.get('castTime', 0),
        'duration': record.get('spellDuration', 0),
        'cooldown': record.get('spellCoolDown', 0),
        'min_range': record.get('targetMinRange', 0.0),
        'max_range': record.get('targetMaxRange', 0.0),
        'ravel_instance_id': record.get('ravelInstanceId', 0),
        # Casting rules (NexusForever Spell.CheckCast / CharacterSpell)
        'global_cooldown_id': record.get('spellCoolDownIdGlobal', 0),
        'global_cooldown_enum': record.get('globalCooldownEnum', 0),
        'threshold_time': record.get('thresholdTime', 0),
        'channel_initial_delay': record.get('channelInitialDelay', 0),
        'channel_max_time': record.get('channelMaxTime', 0),
        'channel_pulse_time': record.get('channelPulseTime', 0),
        'spell_channel_flags': record.get('spellChannelFlags', 0),
        'ability_charge_count': record.get('abilityChargeCount', 0),
        'ability_recharge_time': record.get('abilityRechargeTime', 0),
        'ability_recharge_count': record.get('abilityRechargeCount', 0),
        # Caster vital requirements: Vital id, value and comparison (eval)
        'caster_innate_requirements': [
            [record.get(f'casterInnateRequirement{i}', 0),
             record.get(f'casterInnateRequirementValue{i}', 0),
             record.get(f'casterInnateRequirementEval{i}', 0)]
            for i in (0, 1)
            if record.get(f'casterInnateRequirement{i}', 0)
        ],
        # Caster state the cast needs (Spell4Conditions) and crowd-control
        # states that block it (Spell4CCConditions)
        'caster_conditions_id': record.get('spell4ConditionsIdCaster', 0),
        'caster_cc_conditions_id': record.get('spell4CCConditionsIdCaster', 0),
    }


def should_include_item(record: dict) -> bool:
    """Filter items to include."""
    return record.get('ID', 0) > 0


def transform_items(records: list) -> list:
    """Item2 rows with the item2TypeId of their own display (some name a display made for another slot)."""
    display_types = {d['ID']: d['item2TypeId'] for d in TblExtractor(str(TBL_DIR / 'ItemDisplay.tbl')).extract()}
    return [transform_item(r, display_types) for r in records if should_include_item(r)]


def transform_item(record: dict, display_types: dict = {}) -> dict:
    """Transform item record to Bezgelor format.

    Actual fields from Item2.tbl:
    - ID, itemBudgetId, itemStatId, itemRuneInstanceId, itemQualityId
    - itemSpecialId00, itemImbuementId, item2FamilyId, item2CategoryId
    - item2TypeId, itemDisplayId, itemSourceId, classRequired, raceRequired
    - faction2IdRequired, powerLevel, requiredLevel, requiredItemLevel
    - prerequisiteId, equippedSlotFlags, maxStackCount, maxCharges
    - flags, bindFlags, localizedTextIdName, localizedTextIdTooltip
    """
    return {
        'id': record.get('ID', 0),
        'name_text_id': record.get('localizedTextIdName', 0),
        'tooltip_text_id': record.get('localizedTextIdTooltip', 0),
        'family_id': record.get('item2FamilyId', 0),
        'category_id': record.get('item2CategoryId', 0),
        'type_id': record.get('item2TypeId', 0),
        'quality_id': record.get('itemQualityId', 0),
        'display_id': record.get('itemDisplayId', 0),
        'power_level': record.get('powerLevel', 0),
        'required_level': record.get('requiredLevel', 0),
        'required_item_level': record.get('requiredItemLevel', 0),
        'class_required': record.get('classRequired', 0),
        'race_required': record.get('raceRequired', 0),
        'faction_required': record.get('faction2IdRequired', 0),
        'equipped_slot_flags': record.get('equippedSlotFlags', 0),
        'max_stack_count': record.get('maxStackCount', 1),
        'max_charges': record.get('maxCharges', 0),
        'flags': record.get('flags', 0),
        'bind_flags': record.get('bindFlags', 0),
        'stat_id': record.get('itemStatId', 0),
        'budget_id': record.get('itemBudgetId', 0),
        'item_source_id': record.get('itemSourceId', 0),
        'color_set_id': record.get('itemColorSetId', 0),
        'display_type_id': display_types.get(record.get('itemDisplayId', 0), 0),
    }


def transform_ability_tiers(records):
    """Spell4Base id -> its tiers, for abilities with more than one.

    Each tier is [tierIndex, Spell4 id, abilityPointCost]; the cost is the
    ability points that tier takes on top of the one below (Spell4.abilityPointCost:
    1 per tier except the 4th and 8th upgrades, which cost 5).
    """
    by_base = {}
    for r in records:
        by_base.setdefault(r['spell4BaseIdBaseSpell'], []).append(
            [r['tierIndex'], r['ID'], r['abilityPointCost']])
    return [{'ID': base, 'tiers': sorted(tiers)}
            for base, tiers in sorted(by_base.items()) if len(tiers) > 1]


def _write_json(path: Path, data: dict, fmt: str) -> None:
    """Write one output file, matching the byte format of the committed data.

    fmt is 'compact' (no whitespace after separators), 'spaced' (', ' and
    ': ', used by the split raw dumps) or 'pretty' (indented, the rest).
    """
    with open(path, 'w', encoding='utf-8') as f:
        if fmt == 'compact':
            json.dump(data, f, separators=(',', ':'), ensure_ascii=False)
        elif fmt == 'spaced':
            json.dump(data, f, separators=(', ', ': '), ensure_ascii=False)
        else:
            json.dump(data, f, indent=2, ensure_ascii=False)


def extract_table(tbl_path: Path, config: dict, output_dir: Path) -> bool:
    """Extract and transform a single table."""
    try:
        print(f"Extracting {tbl_path.name}...")

        extractor = TblExtractor(str(tbl_path))
        records = extractor.extract()

        print(f"  Found {len(records)} raw records")

        # `raw` writes the whole rows unchanged; the raw dumps used to be made
        # by hand, so their key is the lower-cased table name.
        if config.get('raw'):
            transformed = records
        else:
            transformed = config['transform'](records)
        print(f"  Transformed to {len(transformed)} records")

        split = config.get('split')
        if split:
            # Split the rows into `split` contiguous parts named after the base
            # (`creatures` -> creatures_part1..4.json). The committed parts use
            # separators=(', ', ': ') rather than the compact spelling.
            total = len(transformed)
            size = (total + split - 1) // split
            for part in range(1, split + 1):
                chunk = transformed[(part - 1) * size:part * size]
                if not chunk and part > 1:
                    break
                output_path = output_dir / f"{config['output']}_part{part}.json"
                _write_json(output_path, {config['key']: chunk}, fmt='spaced')
                print(f"  Wrote {output_path} ({len(chunk)} rows)")
            return True

        output_path = output_dir / config['output']
        fmt = 'compact' if config.get('compact') else 'pretty'
        _write_json(output_path, {config['key']: transformed}, fmt=fmt)
        print(f"  Wrote {output_path}")
        return True

    except FileNotFoundError:
        print(f"  Not found: {tbl_path}", file=sys.stderr)
        return False
    except Exception as e:
        print(f"  Error: {e}", file=sys.stderr)
        return False


def main():
    parser = argparse.ArgumentParser(
        description='Extract WildStar game data for Bezgelor'
    )
    parser.add_argument('tbl_dir', help='Directory containing .tbl files')
    parser.add_argument(
        'output_dir',
        nargs='?',
        help='Output directory (default: ../../apps/bezgelor_data/priv/data/)'
    )
    parser.add_argument(
        '--only',
        nargs='+',
        metavar='TBL',
        help='Only extract these tables (e.g. --only Class.tbl SpellLevel.tbl)'
    )
    parser.add_argument(
        '--texts',
        help='texts.json used by the joins that read English text '
             '(default: the committed apps/bezgelor_data/priv/data/texts.json)'
    )

    args = parser.parse_args()

    tbl_dir = Path(args.tbl_dir)
    global TBL_DIR, TEXTS_PATH
    TBL_DIR = tbl_dir
    if args.texts:
        TEXTS_PATH = Path(args.texts).resolve()
    if not tbl_dir.exists():
        print(f"Error: TBL directory not found: {tbl_dir}", file=sys.stderr)
        sys.exit(1)

    if args.output_dir:
        output_dir = Path(args.output_dir)
    else:
        # Default to bezgelor_data priv/data
        script_dir = Path(__file__).parent
        output_dir = script_dir / '../../apps/bezgelor_data/priv/data'

    output_dir = output_dir.resolve()
    output_dir.mkdir(parents=True, exist_ok=True)

    print(f"TBL source: {tbl_dir}")
    print(f"Output: {output_dir}")
    print()

    success = 0
    failed = 0

    for tbl_name, config in TABLE_CONFIG.items():
        if args.only and tbl_name not in args.only:
            continue
        tbl_path = tbl_dir / config.get('source', tbl_name)
        if extract_table(tbl_path, config, output_dir):
            success += 1
        else:
            failed += 1

    print()
    print(f"Complete: {success} succeeded, {failed} failed")

    if failed > 0:
        print("\nNote: Missing tables is normal - not all tables may be present")
        print("in your .tbl extraction. The server will use placeholder data.")


if __name__ == '__main__':
    main()
