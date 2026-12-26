use super::*;

#[test]
fn shards_combine_and_conflicts_fail() {
    let root = crate::scratch::create("merge-").unwrap();
    let shards = ["0", "1", "2"].map(|name| root.join(name));
    for (shard, image) in shards.iter().zip([Some("a.png"), Some("b.png"), None]) {
        fs::create_dir_all(shard.join("artifacts")).unwrap();
        fs::write(shard.join(BEFORE), "{}").unwrap();
        if let Some(image) = image {
            fs::create_dir(shard.join(REFERENCE)).unwrap();
            fs::write(shard.join(REFERENCE).join(image), image).unwrap();
        }
    }
    fs::write(shards[1].join(REFERENCE).join("a.png"), "a.png").unwrap();
    merge(&root.join("merged"), &shards).unwrap();
    for image in ["a.png", "b.png"] {
        assert_eq!(
            fs::read_to_string(root.join("merged").join(REFERENCE).join(image)).unwrap(),
            image
        );
    }
    fs::write(shards[1].join(REFERENCE).join("a.png"), "other").unwrap();
    assert!(merge(&root.join("conflict"), &shards).is_err());
    assert!(merge(&root.join("empty"), &shards[2..]).is_err());
    crate::scratch::remove(&root).unwrap();
}
