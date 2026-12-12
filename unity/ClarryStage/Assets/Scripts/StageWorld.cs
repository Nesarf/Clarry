using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;

namespace ClarryStage
{
    /// <summary>
    /// The house itself, in three dimensions.
    ///
    /// StageView drew the cast as a row of cards pinned to the screen -- a theatre seen from the
    /// audience. This builds the room they stand in: a floor, four walls, a lamp, and a camera
    /// that looks into it. Same world, the other side of the fourth wall.
    ///
    /// Nothing here needs a scene asset. It is grown at runtime the way the old stage was, so the
    /// repository still keeps no binary .unity file and a fresh clone runs without anyone
    /// arranging anything first.
    ///
    /// Sizes are metres. A capsule is 1.8 m tall because that is roughly how tall a person is;
    /// the room holds a dozen of them without anyone standing in a wall.
    /// </summary>
    public class StageWorld : MonoBehaviour
    {
        public static StageWorld Instance { get; private set; }

        [Header("房间")]
        public float SizeX = 16f;
        public float SizeZ = 12f;
        public float WallHeight = 3.2f;

        Transform _root;
        Camera _camera;

        void Awake()
        {
            Instance = this;
        }

        void Start()
        {
            _root = new GameObject("房间").transform;
            _root.SetParent(transform, false);

            BuildRoom();
            BuildLight();
            BuildCamera();
            BuildDummy();
        }

        // --- 房间 ---------------------------------------------------------------------

        void BuildRoom()
        {
            var floor = GameObject.CreatePrimitive(PrimitiveType.Cube);
            floor.name = "地板";
            floor.transform.SetParent(_root, false);
            floor.transform.localScale = new Vector3(SizeX, 0.2f, SizeZ);
            floor.transform.localPosition = new Vector3(0f, -0.1f, 0f);
            Paint(floor, new Color(0.34f, 0.30f, 0.26f), 0.05f);

            var wall = new Color(0.20f, 0.21f, 0.25f);
            AddBox("北墙", new Vector3(0f, WallHeight / 2f, SizeZ / 2f), new Vector3(SizeX, WallHeight, 0.2f), wall);
            AddBox("南墙", new Vector3(0f, WallHeight / 2f, -SizeZ / 2f), new Vector3(SizeX, WallHeight, 0.2f), wall);
            AddBox("东墙", new Vector3(SizeX / 2f, WallHeight / 2f, 0f), new Vector3(0.2f, WallHeight, SizeZ), wall);
            AddBox("西墙", new Vector3(-SizeX / 2f, WallHeight / 2f, 0f), new Vector3(0.2f, WallHeight, SizeZ), wall);
        }

        void AddBox(string name, Vector3 position, Vector3 scale, Color color)
        {
            var go = GameObject.CreatePrimitive(PrimitiveType.Cube);
            go.name = name;
            go.transform.SetParent(_root, false);
            go.transform.localPosition = position;
            go.transform.localScale = scale;
            Paint(go, color, 0.02f);
        }

        /// <summary>Shares one material per colour instead of one per object: a room built from
        /// forty cubes should not be forty materials.</summary>
        static void Paint(GameObject go, Color color, float smoothness)
        {
            var renderer = go.GetComponent<MeshRenderer>();
            if (renderer is null) return;

            renderer.sharedMaterial = MaterialFor(color, smoothness);
        }

        static readonly Dictionary<(Color, float), Material> _materials = new();

        static Material MaterialFor(Color color, float smoothness)
        {
            if (_materials.TryGetValue((color, smoothness), out var cached)) return cached;

            var shader = Shader.Find("Standard");
            if (shader is null) return null;

            var material = new Material(shader) { color = color };
            if (material.HasProperty("_Glossiness")) material.SetFloat("_Glossiness", smoothness);
            _materials[(color, smoothness)] = material;
            return material;
        }

        // --- 光与相机 -------------------------------------------------------------------

        void BuildLight()
        {
            var go = new GameObject("主光");
            go.transform.SetParent(transform, false);
            go.transform.rotation = Quaternion.Euler(46f, -34f, 0f);

            var light = go.AddComponent<Light>();
            light.type = LightType.Directional;
            light.color = new Color(1f, 0.96f, 0.90f);
            light.intensity = 1.05f;
            light.shadows = LightShadows.Soft;

            RenderSettings.ambientMode = AmbientMode.Flat;
            RenderSettings.ambientLight = new Color(0.24f, 0.25f, 0.30f);
        }

        void BuildCamera()
        {
            var go = new GameObject("主相机");
            go.transform.SetParent(transform, false);
            go.transform.localPosition = new Vector3(0f, 5.2f, -10.5f);
            go.transform.LookAt(new Vector3(0f, 1.3f, 0f));

            _camera = go.AddComponent<Camera>();
            _camera.clearFlags = CameraClearFlags.SolidColor;
            _camera.backgroundColor = new Color(0.04f, 0.05f, 0.07f);
            _camera.fieldOfView = 46f;
            _camera.nearClipPlane = 0.1f;
            _camera.farClipPlane = 200f;
        }

        // --- 一个人 ---------------------------------------------------------------------
        // 不是最终的人物：它只是为了证明房间里站得下人，以后换成从 API 来的那一批。

        void BuildDummy()
        {
            var root = new GameObject("人");
            root.transform.SetParent(_root, false);
            root.transform.localPosition = new Vector3(0f, 0f, 0f);

            var body = GameObject.CreatePrimitive(PrimitiveType.Capsule);
            body.name = "身体";
            body.transform.SetParent(root.transform, false);
            body.transform.localScale = new Vector3(0.55f, 0.85f, 0.55f);
            body.transform.localPosition = new Vector3(0f, 0.85f, 0f);
            Paint(body, new Color(0.55f, 0.42f, 0.13f), 0.30f);

            var head = GameObject.CreatePrimitive(PrimitiveType.Sphere);
            head.name = "头";
            head.transform.SetParent(root.transform, false);
            head.transform.localScale = new Vector3(0.42f, 0.42f, 0.42f);
            head.transform.localPosition = new Vector3(0f, 1.72f, 0f);
            Paint(head, new Color(0.86f, 0.72f, 0.60f), 0.35f);
        }

        /// <summary>Where a person of the given height should stand so their feet touch the floor.</summary>
        public Vector3 FloorPoint(float x, float z) => _root is null
            ? new Vector3(x, 0f, z)
            : _root.TransformPoint(new Vector3(x, 0f, z));

        public Camera Eye => _camera;
    }
}
