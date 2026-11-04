const std = @import("std");
const version = @import("package_version");
test "independent caller validates extracts and owns replacement" {
    try version.validateVersion("1.2.3");
    const pattern: version.Pattern = .{ .prefix = "release=", .suffix = ";" };
    const source = "before release=1.2.3; after";
    try std.testing.expectEqualStrings("1.2.3", try version.extractVersion(source, pattern));
    const updated = try version.replaceVersion(std.testing.allocator, .{
        .contents = source,
        .pattern = pattern,
        .expected = "1.2.3",
        .replacement = "1.2.4",
    });
    defer std.testing.allocator.free(updated);
    try std.testing.expectEqualStrings("before release=1.2.4; after", updated);
    try version.validateFiles(&.{.{ .path = "version", .patterns = &.{pattern} }});
}
