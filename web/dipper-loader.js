(function () {
  "use strict";

  var T = window.THREE;
  var cache = {
    promise: null,
    scene: null,
    clips: {},
    rawClips: []
  };

  function base64ToArrayBuffer(b64) {
    var bin = atob(b64);
    var len = bin.length;
    var bytes = new Uint8Array(len);
    for (var i = 0; i < len; i++) {
      bytes[i] = bin.charCodeAt(i);
    }
    return bytes.buffer;
  }

  function isRootTrack(trackName) {
    var nodeName = (trackName || "").split(".")[0].toLowerCase();
    return (
      nodeName === "hips" ||
      nodeName === "mixamorighips" ||
      nodeName === "root" ||
      nodeName === "armature" ||
      nodeName.indexOf("pelvis") !== -1
    );
  }

  function makeInPlaceClip(sourceClip) {
    if (!sourceClip || !T || !T.AnimationClip) return null;
    var cloned = sourceClip.clone();
    cloned.tracks.forEach(function (tr) {
      if (!/\.position$/.test(tr.name) || !tr.values || tr.values.length < 3) {
        return;
      }
      var vals = tr.values;
      var x0 = vals[0];
      var z0 = vals[2];
      var isRoot = isRootTrack(tr.name);
      for (var i = 0; i < vals.length; i += 3) {
        if (isRoot) {
          vals[i] = x0;
          vals[i + 2] = z0;
        }
      }
    });
    cloned.resetDuration();
    return cloned;
  }

  function classifyClips(animations) {
    var map = {};
    var list = animations || [];
    for (var i = 0; i < list.length; i++) {
      var clip = list[i];
      var inPlace = makeInPlaceClip(clip);
      if (!inPlace) continue;
      var n = (clip.name || "").toLowerCase();
      if (n.indexOf("idle") !== -1 && !map.Idle) map.Idle = inPlace;
      else if (n.indexOf("walk") !== -1 && !map.Walk) map.Walk = inPlace;
      else if (n.indexOf("run") !== -1 && !map.Run) map.Run = inPlace;
      else if (n.indexOf("jump") !== -1 && !map.Jump) map.Jump = inPlace;
    }
    if (!map.Idle && list[0]) {
      map.Idle = makeInPlaceClip(list[0]);
    }
    if (!map.Walk && map.Idle) map.Walk = map.Idle;
    if (!map.Run && map.Walk) map.Run = map.Walk;
    return map;
  }

  function createGLTFLoader() {
    var loader = new T.GLTFLoader();
    try {
      if (T.DRACOLoader) {
        var draco = new T.DRACOLoader();
        draco.setDecoderPath("https://www.gstatic.com/draco/versioned/decoders/1.5.6/");
        loader.setDRACOLoader(draco);
      }
    } catch (e) {}
    return loader;
  }

  function prepareScene(scene) {
    scene.traverse(function (o) {
      if (o.isMesh) {
        if (o.isSkinnedMesh) {
          o.frustumCulled = false;
        } else {
          o.visible = false;
        }
        if (o.material) {
          var mats = Array.isArray(o.material) ? o.material : [o.material];
          mats.forEach(function (mat) {
            if (mat && mat.map) {
              mat.map.encoding = T.sRGBEncoding;
              if (mat.isMeshStandardMaterial) {
                mat.metalness = 0;
                mat.roughness = 1;
              }
            }
          });
        }
      }
    });
    return scene;
  }

  function loadDipperAsset(options) {
    options = options || {};
    if (cache.scene) {
      return Promise.resolve({ scene: cache.scene, clips: cache.clips });
    }
    if (cache.promise) {
      return cache.promise;
    }
    if (!T || !T.GLTFLoader) {
      return Promise.reject(new Error("THREE or GLTFLoader not loaded"));
    }

    cache.promise = new Promise(function (resolve, reject) {
      var loader = createGLTFLoader();

      function onParsed(gltf) {
        if (!gltf || !gltf.scene) {
          reject(new Error("Empty GLTF scene for Dipper"));
          return;
        }
        cache.scene = prepareScene(gltf.scene);
        cache.rawClips = gltf.animations || [];
        cache.clips = classifyClips(cache.rawClips);
        resolve({ scene: cache.scene, clips: cache.clips });
      }

      if (options.url) {
        loader.load(options.url, onParsed, undefined, reject);
        return;
      }

      var b64 = options.base64 || window.__DIPPER_GLB;
      if (!b64) {
        reject(new Error("No Dipper source provided (url or base64)"));
        return;
      }

      try {
        var buffer = base64ToArrayBuffer(b64);
        loader.parse(buffer, "", onParsed, reject);
      } catch (err) {
        reject(err);
      }
    }).catch(function (err) {
      cache.promise = null;
      throw err;
    });

    return cache.promise;
  }

  function createInstance(asset, opts) {
    opts = opts || {};
    var turn = typeof opts.turn === "number" ? opts.turn : 0;
    var targetHeight = typeof opts.height === "number" ? opts.height : 0.178;
    var baseScene = asset && asset.scene ? asset.scene : cache.scene;
    var clips = (asset && asset.clips) || cache.clips || {};

    if (!baseScene) return null;

    var m = (T.SkeletonUtils && T.SkeletonUtils.clone)
      ? T.SkeletonUtils.clone(baseScene)
      : baseScene.clone(true);

    m.traverse(function (o) {
      if (o.isMesh) o.frustumCulled = false;
    });

    var box = new T.Box3().setFromObject(m);
    if (box.isEmpty()) {
      m.updateMatrixWorld(true);
      box.setFromObject(m);
    }
    var size = box.getSize(new T.Vector3());
    var h = size.y || targetHeight;
    var sc = targetHeight / h;

    m.position.set(
      -(box.min.x + size.x * 0.5),
      -box.min.y,
      -(box.min.z + size.z * 0.5)
    );

    var wrap = new T.Group();
    wrap.add(m);
    wrap.scale.setScalar(sc);
    wrap.rotation.y = turn;

    var mixer = new T.AnimationMixer(m);
    var actions = {};
    Object.keys(clips).forEach(function (key) {
      if (clips[key]) {
        actions[key] = mixer.clipAction(clips[key]);
      }
    });

    return {
      wrap: wrap,
      model: m,
      mixer: mixer,
      clips: clips,
      actions: actions
    };
  }

  window.DipperLoader = {
    load: loadDipperAsset,
    createInstance: createInstance,
    makeInPlaceClip: makeInPlaceClip
  };
})();
