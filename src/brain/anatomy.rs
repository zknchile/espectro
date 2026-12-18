use super::Position;

// Adapted from Anderson Winkler's Brain for Blender. See native/assets/brain.md.
const DATA: &[u8] = include_bytes!("../../native/assets/brain.bin");

#[repr(C)]
pub(super) struct Vertex {
    pub position: Position,
    pub occlusion: f32,
    normal: [f32; 3],
}

pub(super) struct Mesh {
    pub vertices: Vec<Vertex>,
    pub indices: Vec<u32>,
}

impl Mesh {
    pub fn new() -> Self {
        let count = u32::from_le_bytes(DATA[..4].try_into().unwrap()) as usize;
        let (points, triangles) = DATA[4..].split_at(count * 10);
        let vertices = points
            .chunks_exact(10)
            .map(|v| {
                // Positions are in 1/256 mm. Use 60 mm per scene unit.
                let axis = |i: usize| i16::from_le_bytes([v[i], v[i + 1]]) as f32 / (256. * 60.);
                Vertex {
                    position: Position {
                        x: axis(0),
                        y: axis(2),
                        z: axis(4),
                    },
                    occlusion: v[6] as f32 / 255.,
                    normal: [v[7], v[8], v[9]].map(|n| n as i8 as f32 / 127.),
                }
            })
            .collect();
        let indices = triangles
            .chunks_exact(4)
            .map(|i| u32::from_le_bytes(i.try_into().unwrap()))
            .collect();
        Self { vertices, indices }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mesh_has_valid_triangles_and_normals() {
        let mesh = Mesh::new();
        assert_eq!(std::mem::size_of::<Vertex>(), 28);
        assert_eq!(std::mem::size_of::<super::super::Cloud>(), 24);
        assert_eq!(mesh.indices.len() % 3, 0);
        assert!(
            mesh.indices
                .iter()
                .all(|&i| (i as usize) < mesh.vertices.len())
        );
        for v in mesh.vertices {
            assert!(v.normal.iter().all(|x| x.is_finite()));
            assert!(v.normal.iter().any(|&x| x != 0.));
            assert!((0.0..=1.0).contains(&v.occlusion));
        }
    }
}
