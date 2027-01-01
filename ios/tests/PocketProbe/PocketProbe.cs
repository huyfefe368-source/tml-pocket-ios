using System;
using Terraria;
using Terraria.ID;
using Terraria.ModLoader;

namespace PocketProbe;

public sealed class PocketProbe : Mod
{
    public override void Load()
    {
        MonoModHooks.Add(typeof(Player).GetMethod(nameof(Player.GetManaCost), new[] { typeof(Item) }),
            (Func<Func<Player, Item, int>, Player, Item, int>)ManaCost);
    }

    private int ManaCost(Func<Player, Item, int> orig, Player player, Item item)
    {
        int cost = orig(player, item);
        if (item.type != ModContent.ItemType<ProbeWand>()) return cost;
        Logger.Info($"PocketProbe.GetManaCost original={cost} result=1");
        return 1;
    }
}

public sealed class ProbeWand : ModItem
{
    public override string Texture => "Terraria/Images/Item_" + ItemID.WandofSparking;
    public override void SetDefaults()
    {
        Item.CloneDefaults(ItemID.WandofSparking);
        Item.mana = 9;
    }

    public override void AddRecipes() => CreateRecipe().AddIngredient(ItemID.DirtBlock).Register();
}
