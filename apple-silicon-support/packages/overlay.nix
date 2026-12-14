final: prev: {
  linux-asahi = final.callPackage ./linux-asahi { };
  uboot-asahi = final.callPackage ./uboot-asahi { };

  # Gravity Linux (M4-class Apple Silicon) components.
  linux-gravity = final.callPackage ./linux-gravity { };
  m1n1-gravity = final.callPackage ./m1n1-gravity { };
  # Build the Mesa fork from the *previous* Mesa, not through `final`: when the
  # module overrides `mesa = prev.mesa-gravity`, resolving `mesa` through
  # `final` here would make mesa-gravity depend on itself.
  mesa-gravity = final.callPackage ./mesa-gravity { mesa = prev.mesa; };
}
