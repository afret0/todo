const Set<String> imageExtensions = {
  'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'
};

bool isImageName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) {
    return false;
  }
  return imageExtensions.contains(name.substring(dot + 1).toLowerCase());
}