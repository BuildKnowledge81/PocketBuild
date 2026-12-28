import UIKit

class ChecksViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    @IBOutlet weak var summary: UILabel!
    @IBOutlet weak var box: RoundView!
    @IBOutlet weak var boxHeight: NSLayoutConstraint!
    @IBOutlet weak var table: UITableView!
    private var checks: [(name: String, passed: Bool)] = []
    private var firstText: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        firstText = summary?.text
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if checks.isEmpty { run() }
    }

    @IBAction func runAgain(_ sender: Any) { run() }
    @IBAction func boxTapped(_ sender: UITapGestureRecognizer) { box.alpha = box.alpha == 1 ? 0.4 : 1 }
    @IBAction func backToChecks(_ segue: UIStoryboardSegue) { summary.text = "Back again" }

    private func isNear(_ color: UIColor?, _ style: UIUserInterfaceStyle, _ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> Bool {
        guard let color = color?.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)) else { return false }
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        return color.getRed(&r, green: &g, blue: &b, alpha: &a) && abs(r - red) < 0.02 && abs(g - green) < 0.02 && abs(b - blue) < 0.02
    }

    private func run() {
        checks = []
        func check(_ name: String, _ passed: Bool) { checks.append((name, passed)) }

        check("Outlets are connected", summary != nil && box != nil && boxHeight != nil && table != nil)
        check("Text and translations", ["Title from the storyboard", "Título del storyboard"].contains(firstText))
        let inset = box.map { abs($0.frame.minX - 20) < 0.5 && abs(view.bounds.width - $0.frame.maxX - 20) < 0.5 } ?? false
        check("Layout follows the constraints", inset && box?.frame.height == 44 && boxHeight?.constant == 44
              && summary.frame.minY >= view.safeAreaInsets.top)
        check("Settings of your own views", box?.radius == 12)
        check("Colors from the asset catalog", isNear(UIColor(named: "Brand"), .light, 0, 0.4, 0.8) && isNear(UIColor(named: "Brand"), .dark, 1, 0.6, 0.2))
        check("Those colors in the storyboard", isNear(box?.backgroundColor, .light, 0, 0.4, 0.8) && isNear(box?.backgroundColor, .dark, 1, 0.6, 0.2))
        check("Taps on a view", box?.gestureRecognizers?.first is UITapGestureRecognizer)
        check("Tabs and their pictures", tabBarController?.viewControllers?.count == 3 && tabBarController?.tabBar.items?.allSatisfy { $0.image != nil && $0.title != nil } == true)
        check("Navigation bar", navigationItem.rightBarButtonItem?.target === self && navigationItem.title != nil)

        let controls = storyboard?.instantiateViewController(withIdentifier: "Controls") as? ControlsViewController
        controls?.view.frame = view.bounds
        controls?.view.layoutIfNeeded()
        controls?.grid.layoutIfNeeded()
        check("Slider, switch and stepper", controls?.slider.value == 0.25 && controls?.toggle.isOn == true && controls?.stepper.value == 3)
        check("Segments, text and progress", controls?.segments.numberOfSegments == 3 && controls?.segments.selectedSegmentIndex == 1
              && controls?.field.placeholder == "Type here" && controls?.progress.progress == 0.5)
        controls?.button.sendActions(for: .touchUpInside)
        controls?.slider.sendActions(for: .valueChanged)
        check("Actions run your code", controls?.taps == 1 && controls?.valueLabel.text == "Value: 0.25")
        check("Lists of outlets", controls?.everything.count == 3)
        check("Stacks and scrolling", controls?.stack.arrangedSubviews.count == 12 && (controls?.stack.frame.width ?? 0) == view.bounds.width - 40)
        check("Grid cells", controls?.grid.visibleCells.first?.bounds.size == CGSize(width: 64, height: 64))
        check("A screen inside a screen", controls?.inner?.view.subviews.first is UILabel)

        let detail = storyboard?.instantiateViewController(withIdentifier: "Detail") as? DetailViewController
        detail?.name = "Checked"
        detail?.loadViewIfNeeded()
        check("Opening screens by name", detail?.nameLabel?.text == "Checked")
        let settings = storyboard?.instantiateViewController(withIdentifier: "Settings") as? UITableViewController
        settings?.loadViewIfNeeded()
        let row = settings.map { $0.tableView($0.tableView, cellForRowAt: IndexPath(row: 1, section: 0)) }
        check("Tables with fixed rows", settings?.tableView.numberOfSections == 2 && settings?.tableView.numberOfRows(inSection: 0) == 2
              && row?.textLabel?.text == "Second" && row?.detailTextLabel?.text == "2")

        let owner = PanelOwner()
        Bundle.main.loadNibNamed("Panel", owner: owner)
        check("Views from xib files", owner.message?.text == "Hello from a xib" && owner.panel?.bounds.width == 300)
        table?.register(UINib(nibName: "PlainCell", bundle: nil), forCellReuseIdentifier: "Plain")
        check("Table cells from xib files", (table?.dequeueReusableCell(withIdentifier: "Plain") as? PlainCell)?.words?.text == "Cell from a xib")
        check("Table cells in the storyboard", (table?.dequeueReusableCell(withIdentifier: "Check") as? CheckCell)?.nameLabel != nil)

        summary?.text = "Passed \(checks.filter(\.passed).count) of \(checks.count)"
        table?.reloadData()
    }

    func tableView(_ table: UITableView, numberOfRowsInSection section: Int) -> Int { checks.count }
    func tableView(_ table: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = table.dequeueReusableCell(withIdentifier: "Check", for: path), check = checks[path.row]
        guard let cell = cell as? CheckCell else { return cell }
        cell.nameLabel.text = check.name
        cell.picture.image = UIImage(systemName: check.passed ? "checkmark.circle.fill" : "xmark.octagon.fill")
        cell.picture.tintColor = check.passed ? .systemGreen : .systemRed
        return cell
    }
    func tableView(_ table: UITableView, didSelectRowAt path: IndexPath) { table.deselectRow(at: path, animated: true) }

    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        guard segue.identifier == "showDetail", let detail = segue.destination as? DetailViewController,
              let cell = sender as? UITableViewCell, let path = table.indexPath(for: cell) else { return }
        detail.name = checks[path.row].name
    }
}
