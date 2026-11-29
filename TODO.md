# Future improvements

- Profile first paint separately from reading/lexing and full text installation. The historical TextKit 2 revision returned its first chunk early; the current preview trades that optimization for immediate access to the full scroll range.
- Measure layout invalidation in exceptionally long wrapped paragraphs before changing the renderer further. Optimize the layout cost without reformatting the original text or losing selection/copy behavior.
