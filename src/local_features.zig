const std = @import("std");

/// Conditions from the feature, activity and gacha tables. Story conditions are
/// deliberately absent from this registry, even when they use the same reader.
pub const Policy = struct {
    enabled: bool = false,
    account_active: std.atomic.Value(bool) = .init(false),
    all_features: std.atomic.Value(bool) = .init(false),
    mutex: std.Thread.Mutex = .{},
    conditions: [128]usize = .{0} ** 128,
    count: usize = 0,

    pub fn setAccount(self: *Policy, uid: u32, successful: bool) void {
        self.all_features.store(false, .release);
        self.account_active.store(self.enabled and successful and uid == 1337, .release);
    }

    pub fn syncUnlock(self: *Policy, unlocked: bool) void {
        self.all_features.store(unlocked and self.account_active.load(.acquire), .release);
    }

    pub fn allowsFeature(self: *Policy, feature: i32) bool {
        return self.account_active.load(.acquire) and (feature == 48 or self.all_features.load(.acquire));
    }

    pub fn remember(self: *Policy, condition: usize) void {
        if (condition == 0) return;
        self.mutex.lock();
        defer self.mutex.unlock();
        for (self.conditions[0..self.count]) |known| if (known == condition) return;
        if (self.count == self.conditions.len) return;
        self.conditions[self.count] = condition;
        self.count += 1;
    }

    pub fn allows(self: *Policy, condition: usize) bool {
        if (!self.account_active.load(.acquire)) return false;
        self.mutex.lock();
        defer self.mutex.unlock();
        for (self.conditions[0..self.count]) |known| if (known == condition) return true;
        return false;
    }
};

test "only the configured local account can unlock registered feature conditions" {
    var policy: Policy = .{ .enabled = true };
    policy.remember(0x1000);
    try std.testing.expect(!policy.allows(0x1000));
    policy.setAccount(1337, false);
    try std.testing.expect(!policy.allows(0x1000));
    policy.setAccount(1338, true);
    try std.testing.expect(!policy.allows(0x1000));
    policy.setAccount(1337, true);
    try std.testing.expect(policy.allows(0x1000));
    try std.testing.expect(!policy.allows(0x2000)); // an unrelated story condition
    try std.testing.expect(!policy.allows(0));
    policy.setAccount(0, false); // new login must revoke the old account first
    try std.testing.expect(!policy.allows(0x1000));
}

test "server unlock applies immediately and is revoked on another login" {
    var policy: Policy = .{ .enabled = true };
    policy.syncUnlock(true);
    try std.testing.expect(!policy.allowsFeature(1));
    policy.setAccount(1337, true);
    try std.testing.expect(policy.allowsFeature(48));
    try std.testing.expect(!policy.allowsFeature(1));
    policy.syncUnlock(true);
    try std.testing.expect(policy.allowsFeature(1));
    try std.testing.expect(policy.allowsFeature(70));
    policy.setAccount(1338, true);
    try std.testing.expect(!policy.allowsFeature(1));
    policy.setAccount(1337, true);
    try std.testing.expect(!policy.allowsFeature(1));
}

test "disabled policy and duplicate or overflowing table entries" {
    var policy: Policy = .{};
    policy.remember(1);
    policy.remember(1);
    try std.testing.expectEqual(@as(usize, 1), policy.count);
    policy.setAccount(1337, true);
    try std.testing.expect(!policy.allows(1));
    for (1..200) |condition| policy.remember(condition);
    try std.testing.expectEqual(policy.conditions.len, policy.count);
}
