import argparse
import shutil
from pathlib import Path

import coremltools as ct
from ultralytics import YOLO


def export_tflite(model: YOLO) -> None:
    model.export(format="tflite", data="data.yaml", int8=True)


def export_coreml(model: YOLO) -> None:
    # The Flutter iOS plugin expects a CoreML detector pipeline that Vision can
    # expose as object observations. YOLO26 end-to-end exports ignore nms=True,
    # so force the standard detection head for the export step.
    model.model.end2end = False
    model.model.model[-1].end2end = False
    output_path = Path(model.export(format="coreml", nms=True))

    spec = ct.models.MLModel(str(output_path)).get_spec()
    output_names = {output.name for output in spec.description.output}
    if output_names != {"confidence", "coordinates"}:
        raise RuntimeError(
            f"CoreML export is not a Vision detector pipeline: {sorted(output_names)}"
        )

    target_path = Path("best.mlpackage")
    if output_path.resolve() != target_path.resolve():
        if target_path.exists():
            shutil.rmtree(target_path)
        shutil.copytree(output_path, target_path)


def main() -> None:
    parser = argparse.ArgumentParser(description="Export StreetRadar YOLO assets.")
    parser.add_argument(
        "--format",
        choices=("tflite", "coreml"),
        default="tflite",
        help="Export target format.",
    )
    args = parser.parse_args()

    model = YOLO("best.pt")
    if args.format == "coreml":
        export_coreml(model)
    else:
        export_tflite(model)


if __name__ == "__main__":
    main()
