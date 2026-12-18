# Brain mesh and preview

[Brain for Blender](https://brainder.org/research/brain-for-blender/) by Anderson Winkler is licensed under [CC BY-SA 3.0 Unported](https://creativecommons.org/licenses/by-sa/3.0/). The adapted mesh in `brain.bin`, the rendered preview in `docs/cerebro-3d.mp4`, and the 3D Brain segment in `docs/espectro-ten-modes.gif` are distributed under the same license.

The source files are the two pial hemispheres from [pial_Full_obj](https://s3.us-east-2.amazonaws.com/brainder/software/brain4blender/smallfiles/pial_Full_obj.tar.bz2) and Brain-Stem, Left-Cerebellum-Cortex and Right-Cerebellum-Cortex from [subcortical_obj](https://s3.us-east-2.amazonaws.com/brainder/software/brain4blender/smallfiles/subcortical_obj.tar.bz2).

The adaptation reorients and centers the surfaces, clusters vertices on a 1.46 mm grid, smooths the geometry, computes normals and bakes ambient occlusion from 128 directions. The preview adds translucent peach and blue shading and amber, mint green, and fuchsia clouds driven by simulated music levels. Activity is artistic and does not represent measurements of brain function.

## Binary layout

All multibyte fields are little-endian. A 32-bit unsigned vertex count precedes the packed 10-byte vertex records. Each holds three signed 16-bit coordinates in 1/256 mm, one unsigned occlusion byte and three signed normal bytes scaled by 127. The remaining bytes are zero-based 32-bit unsigned triangle indices.
