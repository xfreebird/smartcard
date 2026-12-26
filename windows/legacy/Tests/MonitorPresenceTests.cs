namespace MoldSign.Core.Tests;

// Synthetic PC/SC status snapshots only. No Windows service, reader or window is needed.
public sealed class MonitorPresenceTests
{
    [Fact]
    public void Login_with_a_card_already_present_and_ongoing_presence_do_not_open_a_window()
    {
        var watch = new MonitorPresence();
        var present = new ReaderStatus("test reader", true, EventCount: 22);
        Assert.False(watch.Update([present]));
        Assert.False(watch.Update([present]));
        Assert.False(watch.Update([present with { Mute = true }]));
        Assert.False(watch.Update([present with { CardPresent = false }]));
        Assert.True(watch.Update([present]));
        Assert.False(watch.Update([present]));
        Assert.False(watch.Update([]));
    }

    [Fact]
    public void Detect_a_new_card_in_any_reader_including_an_already_populated_new_reader()
    {
        var watch = new MonitorPresence();
        var first = new ReaderStatus("test A", true);
        var second = new ReaderStatus("test B", true);
        Assert.False(watch.Update([]));
        Assert.False(watch.Update([first with { CardPresent = false }]));
        Assert.True(watch.Update([first]));
        Assert.True(watch.Update([first, second]));
        Assert.False(watch.Update([second, first]));
        Assert.False(watch.Update([second]));
        Assert.True(watch.Update([first, second]));
        Assert.False(watch.Update([first, second]));
    }

    [Fact]
    public void Counter_changes_detect_fast_swaps_and_wraparound_once()
    {
        var watch = new MonitorPresence();
        var status = new ReaderStatus("test", true, EventCount: 65533);
        Assert.False(watch.Update([status]));
        Assert.True(watch.Update([status with { EventCount = 65535 }]));
        Assert.True(watch.Update([status with { EventCount = 1 }]));
        Assert.False(watch.Update([status with { EventCount = 1 }]));
    }
}
