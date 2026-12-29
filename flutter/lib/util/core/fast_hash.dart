int fastHash(String string) {
  var hash = 0x811c9dc5;

  for (var i = 0; i < string.length; i++) {
    final codeUnit = string.codeUnitAt(i);

    hash ^= codeUnit >> 8;
    // External: JavaScript numbers lose integer precision above 53 bits.
    hash = (hash * 0x01000193) & 0xFFFFFFFF;

    hash ^= codeUnit & 0xFF;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }

  return hash & 0x7FFFFFFF;
}
