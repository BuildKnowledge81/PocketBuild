import UIKit

/// Its corner radius is set in the storyboard.
@IBDesignable
class RoundView: UIView {
    @IBInspectable var radius: CGFloat = 0 {
        didSet { layer.cornerRadius = radius }
    }
}

class CheckCell: UITableViewCell {
    @IBOutlet weak var nameLabel: UILabel!
    @IBOutlet weak var picture: UIImageView!
}

class PlainCell: UITableViewCell {
    @IBOutlet weak var words: UILabel!
}

class PanelOwner: NSObject {
    @IBOutlet var panel: UIView!
    @IBOutlet weak var message: UILabel!
}

class DetailViewController: UIViewController {
    @IBOutlet weak var nameLabel: UILabel!
    var name = "Name"

    override func viewDidLoad() {
        super.viewDidLoad()
        nameLabel?.text = name
    }
}

class ControlsViewController: UIViewController, UICollectionViewDataSource, UITextFieldDelegate {
    @IBOutlet weak var valueLabel: UILabel!
    @IBOutlet weak var slider: UISlider!
    @IBOutlet weak var toggle: UISwitch!
    @IBOutlet weak var stepper: UIStepper!
    @IBOutlet weak var segments: UISegmentedControl!
    @IBOutlet weak var field: UITextField!
    @IBOutlet weak var progress: UIProgressView!
    @IBOutlet weak var button: UIButton!
    @IBOutlet weak var grid: UICollectionView!
    @IBOutlet weak var stack: UIStackView!
    @IBOutlet var everything: [UIView]!
    private(set) var taps = 0
    private(set) var inner: UIViewController?

    @IBAction func sliderMoved(_ sender: UISlider) { valueLabel.text = String(format: "Value: %.2f", sender.value) }
    @IBAction func buttonTapped(_ sender: UIButton) {
        taps += 1
        sender.setTitle("Tapped \(taps) times", for: .normal)
    }
    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        if segue.identifier == "embedded" { inner = segue.destination }
    }
    func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int { 12 }
    func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        view.dequeueReusableCell(withReuseIdentifier: "Square", for: path)
    }
    func textFieldShouldReturn(_ field: UITextField) -> Bool { field.resignFirstResponder() }
}
